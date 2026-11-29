//
//  CachingTileOverlayRenderer.swift
//  OpenHikes
//
//  Draws map tiles from the cache, falling back to clipped lower-zoom tiles
//  while higher-zoom tiles load. This avoids the blank/flickering tiles seen
//  with MKTileOverlayRenderer when zooming hard.
//
//  Adapted from stadiamaps/mapkit-caching-tile-overlay, modernized to use
//  async tile loading and a lock-protected in-flight set.
//

import MapKit
import os
import Synchronization

// Why the tile loads below go through a gate at all:
//
// `loadTileIfNeeded` spawns one unstructured `Task` per cache-missed tile, and
// nothing about the draw pass bounds how many of those there are. Normally
// that's a handful. But right after fitting the map to a freshly-imported
// route, MapKit's zoom-to-fit animation calls `draw(_:zoomScale:in:)` across
// many tiles and zoom levels in quick succession, and since a fresh route has
// nothing cached yet, every one of them is a miss. That can fire off dozens of
// Tasks together, each blocking a thread in Swift's small cooperative pool on
// synchronous filesystem work (slower still on the Simulator). The pool
// doesn't grow to absorb that — it backs up, and since MapKit's own
// tile-rendering dispatch competes for the same cores, the whole map
// can appear to freeze, including after switching providers (the new
// overlay's tile loads queue up behind the same jam).
//
// The gate is shared with the bulk downloader, and these loads take it at
// `.interactive` — see `TileLoadGate` for what that guarantees.
//
// What takes a slot is a request: for a tile on no disk, or the refresh of
// saved coverage past its age. A slot is held for as long as a server takes
// to answer, which on one bar can be the session's whole idle timeout, so a
// tile on disk never waits for one, however old it is. It is read and drawn
// first, and saved coverage past its age is refreshed behind the drawn copy
// and drawn again when fresh bytes land; see `load(_:from:through:)`.

/// `@unchecked Sendable` for the same reason ``TileOverlay`` is: it is an
/// `MKOverlayRenderer` (which the MapKit SDK does not declare `Sendable`)
/// whose own mutable state — the in-flight set, the failure log and the
/// pending retry wake-up — lives behind `Mutex`es, and whose tile loads run
/// as unstructured tasks off the main thread. The one member that genuinely
/// requires the main thread, `setNeedsDisplay`, is called through an explicit
/// hop at every one of those sites.
///
/// The annotation stays `@unchecked` only because of the superclass: every
/// stored property below is `Sendable` on its own.
nonisolated final class CachingTileOverlayRenderer: MKOverlayRenderer, TileCacheObserver, @unchecked Sendable {
    private struct Fallback {
        let image: TileImage
        let sourceRect: CGRect
    }

    private static let logger = Logger(subsystem: "OpenHikes", category: "TileRenderer")

    /// How many zoom levels to walk up looking for a tile to crop for overzoom.
    private let maxFallbackDepth = 8

    /// Tiles currently being fetched, each holding the screen rects waiting on
    /// it, so a duplicate request is avoided without leaving the tiles that
    /// were folded into it with nothing to redraw them.
    ///
    /// Overzoomed tiles share one ancestor: sixteen screen tiles at z21 all
    /// want the same z19 bytes. Only the first asks, and if the arrival
    /// invalidated only the asker's rect, the other fifteen would stay blank
    /// until an unrelated pan or zoom happened to redraw them.
    private let inFlight = Mutex([String: [MKMapRect]]())

    /// Tiles whose requests failed (500, timeout, undecodable, 404), and when
    /// each may be asked for again. Skipping them is what stops a failed tile
    /// spinning a request/redraw loop; expiring the skip is what stops a
    /// transient server error leaving a permanent hole in the map. See
    /// ``TileFailureLog``.
    ///
    /// A load ``TileNetworkPolicy`` refused never enters this log — no server
    /// was asked, so there is nothing to back off from. Those go in
    /// ``suppressed`` instead.
    private let failures = Mutex(TileFailureLog())

    /// Tiles the network policy declined to request, and that are not in the
    /// cache either. Skipped until the policy changes its mind.
    ///
    /// Without this the offline map is undamped: `draw` misses on every
    /// uncached tile every pass, and each miss spends an unstructured `Task`,
    /// two failed disk lookups and two ``TileLoadGate`` hops to be told the
    /// same "no" again — the per-tile-per-pass cost the failure log exists to
    /// avoid, and it lands hardest on the case this app is built for, panning
    /// the edge of a downloaded region with no signal.
    ///
    /// Held with no expiry, exactly as ``TileFailureLog/mayAttempt(_:at:isOnline:)``
    /// holds failures offline: the policy transition is the only thing that
    /// can make one of these loadable, and it always arrives as a path update
    /// — a tile cannot quietly appear on disk in the meantime, because a
    /// policy blocking the map blocks the bulk downloader first.
    private let suppressed = Mutex(Set<String>())

    /// The point past which remembering suppressed tiles costs more than the
    /// re-asking it saves. Dropping the lot is safe — it buys one extra pass
    /// of misses, not a wrong tile — so this needs no eviction order, unlike
    /// ``TileRetryPolicy/maximumTrackedFailures``, whose entries carry
    /// deadlines that differ.
    private static let maximumSuppressedTiles = 1024

    /// Saved coverage past its age, drawn as it is and being refreshed behind
    /// its copy, and the refreshes of it that failed. One lock for both, so a
    /// refresh is started, joined or held back in one step: two loads reading
    /// the same saved copy cannot both start one, and a refresh that is
    /// finishing has recorded its outcome before the next may start.
    private struct Refreshes {
        /// Keys whose refresh is under way, each holding the rects that missed
        /// on the saved copy and were drawn with it. A rect that found the copy
        /// in memory instead, such as an overzoomed tile cropped from it, is
        /// not here. The fresh bytes reach it through the tile's own map rect,
        /// so nothing has to record it; see
        /// ``CachingTileOverlayRenderer/finishRefresh(_:forKey:at:)``.
        ///
        /// Apart from ``inFlight``, which holds rects with nothing drawn yet.
        /// A refresh can wait a long time for a slot, and its copy's memory
        /// entry lapses meanwhile. A draw that misses then reads the copy back
        /// through an ordinary load, which finds the refresh here and joins it
        /// rather than asking for a second.
        var underWay: [String: [MKMapRect]] = [:]
        /// Refreshes that failed — the server answered badly, or had asked
        /// through `Retry-After` to be left alone — and when each may be asked
        /// for again.
        ///
        /// Not ``failures``, which skips the whole tile. The saved copy has to
        /// stay drawable while its refresh backs off, and a backoff floored by
        /// a fifteen-minute `Retry-After` outlasts the copy's memory entry, so
        /// recorded there it would take saved ground off the map for the rest
        /// of it. Here only the request waits: the copy is read and drawn
        /// again whenever its entry lapses, and the server is asked nothing
        /// until the backoff has run out, so a refresh that keeps failing
        /// cannot become a request per draw. No retry wake is armed for these,
        /// because a redraw would only paint the copy again. The next refresh
        /// is asked for by the next draw that misses, as it always was.
        ///
        /// Each failure waits the copy's recheck interval, or the server's
        /// deadline if that is later, where a failed tile waits five seconds
        /// at first. That is how long the old path left a tile alone after
        /// its refresh failed: it drew the copy then, and the copy answered
        /// for the interval. This copy was drawn before its refresh waited for
        /// a slot, so its entry can lapse moments after the refresh fails, and
        /// only this keeps the next request from coming sooner.
        var failures = TileFailureLog(
            policy: TileRetryPolicy(delays: [.seconds(TileCache.staleCoverageRecheckInterval)])
        )
    }

    private let refreshes = Mutex(Refreshes())

    #if DEBUG
    /// Redraws asked for, by tile, and the rects of the latest; see
    /// ``redrawCount(at:)`` and ``latestRedraw(at:)``.
    private let redraws = Mutex([String: (count: Int, latest: [MKMapRect])]())
    #endif

    /// The pending "a backoff has elapsed, redraw" wake-up, and when it fires.
    /// At most one is scheduled at a time: a redraw retries every tile that
    /// has come due, so the earliest deadline covers all of them.
    private struct RetryWake {
        var task: Task<Void, Never>?
        var dueAt: ContinuousClock.Instant?
    }

    private let retryWake = Mutex(RetryWake())

    private let tileOverlay: TileOverlay

    /// The cache this renderer answers to — the overlay's, never the app's
    /// singleton. ``TileOverlay/cache`` is injectable precisely so a test can
    /// hand over one wired to a stub transport and its own directories, and a
    /// renderer that reached for `TileCache.shared` instead would register its
    /// network-policy listener on, and read `isOnline` from, a cache the
    /// overlay has nothing to do with.
    private var cache: TileCache { tileOverlay.cache }

    /// Where a load that may need a request waits for a slot. The app's
    /// gate, shared with the bulk downloader, unless a test hands over one
    /// of its own — for the reason ``OfflineTileDownloader``'s is
    /// injectable: the shared one is live in the host app, and a suite that
    /// filled it would stall whatever else is drawing there.
    private let gate: TileLoadGate

    init(overlay: TileOverlay, gate: TileLoadGate = .shared) {
        tileOverlay = overlay
        self.gate = gate
        super.init(overlay: overlay)
        // Retry tiles once interactive fetching is allowed (on the main queue).
        overlay.cache.addObserver(self)
    }

    deinit {
        tileOverlay.cache.removeObserver(self)
        retryWake.withLock { $0.task?.cancel() }
    }

    /// `TileCacheObserver` — network policy allows interactive requests again:
    /// forget past failures and redraw so the tiles get requested immediately.
    ///
    /// Still a wholesale clear rather than a backoff reset, because this is
    /// the one event that invalidates every past failure at once: they were
    /// all recorded against a network that no longer applies. Failed
    /// refreshes of saved coverage go too. The cache retires the stale copies'
    /// memory entries on the same transition, so the redraw reads them back
    /// and asks for each refresh again.
    func tileCacheDidUnblockInteractiveFetches() {
        let clearedCount = failures.withLock { $0.removeAll() }
            + refreshes.withLock { $0.failures.removeAll() }
        suppressed.withLock { $0.removeAll() }
        cancelRetryWake()
        #if DEBUG
        if clearedCount > 0 {
            Self.logger.debug(
                "Interactive fetching restored — clearing \(clearedCount, privacy: .public) failed tile(s)"
            )
        }
        #endif
        setNeedsDisplay()
    }

    // MARK: Retry scheduling

    /// Arranges a redraw for when the soonest-eligible failed tile comes due.
    ///
    /// Without this, a retry only happens when something else causes a draw
    /// pass — so a user who stops panning keeps staring at the hole. With it,
    /// the map heals itself while sitting still.
    ///
    /// This is the redraw-on-failure loop the renderer was originally written
    /// to avoid, made safe by being bounded: one wake-up at a time however
    /// many tiles failed, and each tile's own deadline grows 5 s → 15 s →
    /// 45 s → 2 min → 5 min, so a genuinely absent tile settles at one redraw
    /// every five minutes rather than one per draw pass.
    ///
    /// Called from the end of every draw pass as well as from a failure,
    /// because a wake-up clears itself when it fires and the pass it triggers
    /// need not record a new failure to re-arm it. A tile five failures deep
    /// waits five minutes; a tile that came due in the same pass and *loaded*
    /// removes itself from the log. Re-arming only on failure left the deep
    /// one with no timer behind it, healing only if the user panned or the
    /// network reconnected — which is the situation this exists to fix.
    private func scheduleRetryWake() {
        // Offline, `TileFailureLog` holds every failed tile indefinitely and
        // the reconnect notification is what releases them — so there is
        // nothing for a timer to make eligible.
        guard cache.isOnline,
              let due = failures.withLock({ $0.earliestRetry(after: .now) })
        else { return }

        retryWake.withLock { wake in
            // A wake-up already scheduled at or before this deadline covers it.
            if wake.task != nil, let pending = wake.dueAt, pending <= due { return }
            wake.task?.cancel()
            wake.dueAt = due
            wake.task = Task { [weak self] in
                try? await Task.sleep(until: due, clock: ContinuousClock())
                guard !Task.isCancelled, let self else { return }
                retryWake.withLock { $0.task = nil; $0.dueAt = nil }
                await MainActor.run { self.setNeedsDisplay() }
            }
        }
    }

    private func cancelRetryWake() {
        retryWake.withLock { wake in
            wake.task?.cancel()
            wake.task = nil
            wake.dueAt = nil
        }
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let overlay = tileOverlay
        let overlayRect = overlay.boundingMapRect
        let tileMapSize = Double(overlay.tileSize.width) / Double(zoomScale)
        let zoom = Self.zoomLevel(for: zoomScale, tileWidth: overlay.tileSize.width)
        // Nothing at all when zoomed out past the overlay's floor — no
        // fallback, no fetch. Every base map leaves `minimumZ` at
        // MKTileOverlay's zero today; the floor is for an overlay whose tiles
        // are not worth a request at a scale nobody walks.
        guard zoom >= overlay.minimumZ else { return }

        let columns = Self.tiles(
            from: mapRect.minX - overlayRect.origin.x,
            to: mapRect.maxX - overlayRect.origin.x,
            size: tileMapSize
        )
        let rows = Self.tiles(
            from: mapRect.minY - overlayRect.origin.y,
            to: mapRect.maxY - overlayRect.origin.y,
            size: tileMapSize
        )
        // Column/row count at this zoom — used to keep tile indices in range.
        let tileCount = 1 << zoom

        for x in columns {
            for y in rows {
                let tileRect = MKMapRect(
                    x: Double(x) * tileMapSize,
                    y: Double(y) * tileMapSize,
                    width: tileMapSize,
                    height: tileMapSize
                )
                // MapKit can hand out columns/rows outside the valid tile grid
                // while panning/scrolling continuously around the world (or
                // near the poles) — an unnormalized path produces an invalid
                // request URL the tile server rejects, leaving that spot blank.
                // Normalize before it's used for caching, fallback, or fetching.
                let path = MKTileOverlayPath(
                    x: SlippyTileMath.wrap(x, to: tileCount),
                    y: SlippyTileMath.clamp(y, to: tileCount),
                    z: zoom,
                    contentScaleFactor: contentScaleFactor
                )
                let drawRect = rect(for: tileRect)

                if let image = overlay.cachedImage(at: path) {
                    drawImage(image, in: drawRect, context: context)
                    overlay.offerTileDrawnFromMemory(at: path)
                } else {
                    let fallback = fallback(for: path, in: overlay)
                    if let fallback {
                        drawImage(
                            fallback.image,
                            in: drawRect,
                            context: context,
                            sourceRect: fallback.sourceRect
                        )
                    }
                    loadTileIfNeeded(
                        for: path,
                        in: tileRect,
                        overlay: overlay,
                        drewSomething: fallback != nil
                    )
                }
            }
        }

        // Every exit from `loadTileIfNeeded` above can leave a tile waiting on
        // a deadline with no wake-up behind it — a tile skipped for still
        // being inside its backoff, or one that loaded and cleared the failure
        // whose wake happened to be the timer everything else was riding on.
        // Re-arming here makes it one call per pass rather than one per tile,
        // and makes the invariant unconditional: after any draw, the soonest
        // surviving deadline has a timer on it.
        scheduleRetryWake()
    }

    /// The columns, or rows, of tiles `size` wide that a draw rect spanning
    /// `start` to `end` covers: from the tile holding its first point to the
    /// tile holding its last.
    ///
    /// MapKit's draw rects are aligned to tile edges, so `end` is the first
    /// edge of the next tile over, and that tile is not the rect's to draw.
    /// Rounding `end` down took it as well, one column and one row past every
    /// rect: on the iOS 27.2 simulator, which draws overlays 512 points
    /// across, nine lookups for four tiles, and for each that missed a load,
    /// or a refresh of saved coverage past its age, for ground outside the
    /// rect. A span with no width still covers the tile it sits in, so the
    /// range is never reversed, which would trap.
    private static func tiles(from start: Double, to end: Double, size: Double) -> ClosedRange<Int> {
        let first = Int(floor(start / size))
        return first...max(first, Int(ceil(end / size)) - 1)
    }

    // MARK: Loading

    /// Which tile to actually fetch for a path the draw pass missed on, or
    /// `nil` when asking would achieve nothing.
    ///
    /// Beyond the source's maximum zoom no real tile exists, so the bytes come
    /// from the deepest real ancestor and the fallback step crops them. But
    /// they are also *filed* under that ancestor's key, while `draw` looks up
    /// the screen path — so above `maximumZ` the two keys can never agree, the
    /// lookup misses on every pass, and this runs unconditionally however warm
    /// the cache is.
    ///
    /// Answering with the ancestor anyway is what closed the loop: the load
    /// finds it in the memory tier, returns `true`, and the caller redraws —
    /// which misses again. That is the request/redraw cycle the failure branch
    /// below is written to avoid, reached through the success branch instead,
    /// and it spins one task, a memory lookup and a full main-thread redraw per
    /// visible tile for as long as the map stays overzoomed, on a device
    /// nobody is touching. `nil` says the ancestor is already in memory, so
    /// there is nothing to fetch and nothing to invalidate.
    static func fetchPath(
        drawing path: MKTileOverlayPath,
        maximumZ: Int,
        isCached: (MKTileOverlayPath) -> Bool
    ) -> MKTileOverlayPath? {
        guard path.z > maximumZ else { return path }
        let ancestor = path.ancestor(atZoom: maximumZ)
        return isCached(ancestor) ? nil : ancestor
    }

    /// Whether this pass should ask for `key` at all.
    ///
    /// Two reasons not to, and they are not the same reason. A tile whose
    /// request failed waits out a backoff — until it expires, or until the
    /// policy transition clears the log outright. A tile the policy refused
    /// was never asked for, so it has no backoff to wait out and only that
    /// transition can release it.
    private func mayAsk(for key: String) -> Bool {
        let isOnline = cache.isOnline
        guard failures.withLock({ $0.mayAttempt(key, at: .now, isOnline: isOnline) }) else { return false }
        return !suppressed.withLock { $0.contains(key) }
    }

    private func loadTileIfNeeded(
        for path: MKTileOverlayPath,
        in tileRect: MKMapRect,
        overlay: TileOverlay,
        drewSomething: Bool
    ) {
        guard let fetchPath = Self.fetchPath(
            drawing: path,
            maximumZ: overlay.maximumZ,
            isCached: { overlay.cachedImage(at: $0) != nil }
        ) else {
            // The ancestor is in memory, so there is nothing to fetch — but
            // this pass may still have drawn nothing from it. Several
            // overzoomed screen tiles share one ancestor, and a sibling's load
            // can land between this pass's fallback lookup and this one,
            // leaving a blank tile with no invalidation behind it.
            //
            // Re-asking before invalidating is what keeps that from becoming
            // the redraw loop this guard exists to prevent: the redraw is
            // issued only when the fallback can now find something, and once
            // it can, the next pass draws it and reports `drewSomething`.
            if !drewSomething, fallback(for: path, in: overlay) != nil {
                Task { @MainActor [weak self] in self?.setNeedsDisplay(tileRect) }
            }
            return
        }

        let key = fetchPath.cacheKey

        guard mayAsk(for: key) else { return }

        let isNew = inFlight.withLock { pending -> Bool in
            guard pending[key] == nil else {
                // A stalled fetch can be drawn over more than once. Redrawing
                // a rect already waiting achieves nothing, and skipping it is
                // what keeps this list the size of the screen rather than the
                // size of however long the network took.
                if pending[key]?.contains(where: { MKMapRectEqualToRect($0, tileRect) }) == false {
                    pending[key]?.append(tileRect)
                }
                return false
            }
            pending[key] = [tileRect]
            return true
        }
        guard isNew else { return }

        // Deliberately *not* @MainActor: the overlay's loads run on their
        // caller's executor, and once one finds the tile it offers it to
        // AutoSaveTileStore, which can move it into durable storage
        // synchronously. The loads' own disk reads and writes leave the main
        // thread by themselves (the cache's halves are `@concurrent`), and a
        // request is an `await` that holds no thread at all. Keeping this Task
        // unisolated keeps the move off the main thread too, instead of
        // stalling it every scroll/zoom.
        //
        // Saved coverage past its age comes back `.stale`, already in memory.
        // `finishLoad` draws it, and says whether this load is the one to
        // refresh it behind the drawn copy.
        let loadGate = gate
        Task { [weak self] in
            let disposition = await Self.load(fetchPath, from: overlay, through: loadGate)
            guard await self?.finishLoad(disposition, forKey: key, in: tileRect, at: fetchPath) == true else {
                return
            }
            let refreshed = await Self.refresh(fetchPath, from: overlay, through: loadGate)
            await self?.finishRefresh(refreshed, forKey: key, at: fetchPath)
        }
    }

    /// Draws or records what a load came to, for every rect waiting on it, and
    /// says whether a refresh is to follow: `true` only for saved coverage past
    /// its age, drawn here, whose refresh is not already under way or backing
    /// off.
    private func finishLoad(
        _ disposition: TileLoadDisposition,
        forKey key: String,
        in tileRect: MKMapRect,
        at fetchPath: MKTileOverlayPath
    ) async -> Bool {
        let waiting = inFlight.withLock { $0.removeValue(forKey: key) ?? [tileRect] }
        switch disposition {
        case .loaded:
            // A tile that loads clears its own failure history, so a later
            // failure starts its backoff fresh rather than inheriting the
            // last run of bad luck.
            failures.withLock { $0.recordSuccess(key) }
            // Redraw every rect these bytes cover — the asker, plus any
            // overzoomed sibling whose request was folded into it.
            await redraw(waiting, forKey: key)
        case .stale:
            // Drawn without touching either failure log. Nothing was asked of
            // a server, and clearing a backoff here would undo the one a
            // failed refresh of this copy is waiting out.
            let startsRefresh = joinOrStartRefresh(forKey: key, showing: waiting)
            await redraw(waiting, forKey: key)
            return startsRefresh
        case .failed:
            // Deliberately no redraw here: redrawing *on* failure is what
            // spun the request loop. The retry instead rides a wake-up
            // scheduled for when the backoff expires.
            //
            // A server that answered 429 or 503 with `Retry-After` named
            // its own deadline, and that is fed in as a floor rather than
            // as a second mechanism: the tile waits for whichever is
            // longer. Read before the lock, since it takes the cache's.
            let serverDeadline = tileOverlay.retryDeadline(at: fetchPath)
            let retryAt = failures.withLock { log in
                log.recordFailure(key, at: .now, notBefore: serverDeadline)
            }
            scheduleRetryWake()
            #if DEBUG
            let seconds = ContinuousClock.now.duration(to: retryAt).components.seconds
            Self.logger.debug(
                "Tile \(key, privacy: .public) failed — retry in \(seconds, privacy: .public)s (TileRequests log)"
            )
            #endif
        case .suppressed:
            // No request was made, so there is no server failure to back
            // off — just a tile not worth asking about again until the
            // policy changes. The cache observer clears these and redraws
            // when it does.
            suppressed.withLock { keys in
                if keys.count >= Self.maximumSuppressedTiles { keys.removeAll() }
                keys.insert(key)
            }
        }
        return false
    }

    /// Asks MapKit to draw `rects` again. `setNeedsDisplay` must run on the
    /// main thread (a MapKit/UIKit requirement that isn't statically
    /// enforced), hence the hop. `key` is what the test seam counts by.
    private func redraw(_ rects: [MKMapRect], forKey key: String) async {
        guard !rects.isEmpty else { return }
        await MainActor.run {
            for rect in rects { self.setNeedsDisplay(rect) }
        }
        #if DEBUG
        redraws.withLock { redraws in
            redraws[key] = (redraws[key, default: (0, [])].count + 1, rects)
        }
        #endif
    }

    /// Loads a tile the draw pass missed, asking the disk before the gate.
    ///
    /// A slot is held for as long as a server takes to answer, which on one
    /// bar on a ridge can be the session's whole idle timeout, and the map
    /// may hold every slot at once. Every load used to take one before it
    /// read the disk, so a tile already there waited for one of those
    /// requests to end before it was even read: a map saved for offline use
    /// stayed off the screen behind requests for the tiles around it. The
    /// disk needs no slot, so it goes first, and only a tile it cannot
    /// answer queues.
    ///
    /// That includes saved coverage past its age, which comes back `.stale`:
    /// in memory and drawn as it is, with its refresh made behind it by
    /// ``refresh(_:from:through:)``. It used to be refreshed before it was
    /// drawn, so a map downloaded more than a week before a hike waited, tile
    /// by tile, for a slot and then for its own request before any of it
    /// appeared.
    ///
    /// The gate still bounds every request the map makes, and the decode,
    /// write and auto-save move that follow one. What runs ahead of it is a
    /// lookup, a few stats and one small read, then the auto-save offer for a
    /// tile it finds, which moves a browsed tile near the auto-saved hike's
    /// route into durable storage. For a tile on no disk, which is every tile
    /// of the zoom-to-fit this file's header describes, only the stats run
    /// before the load queues as it always did. That load asks the disk
    /// again, since a download may have saved the tile while it waited.
    private static func load(
        _ path: MKTileOverlayPath,
        from overlay: TileOverlay,
        through gate: TileLoadGate
    ) async -> TileLoadDisposition {
        if let stored = await overlay.loadStoredTile(at: path) { return stored }
        return await underSlot(of: gate) { await overlay.cacheTile(at: path) }
    }

    /// Finds the nearest cached lower-zoom tile and identifies the relevant
    /// source region without allocating a cropped image.
    private func fallback(for path: MKTileOverlayPath, in overlay: TileOverlay) -> Fallback? {
        var ancestor = path
        for depth in 1...maxFallbackDepth where ancestor.z > 0 {
            ancestor = ancestor.parent
            if let image = overlay.cachedImage(at: ancestor) {
                return Fallback(
                    image: image,
                    sourceRect: cropRect(depth: depth, path: path, imageSize: image.size)
                )
            }
        }
        return nil
    }

    // MARK: Drawing

    private func drawImage(
        _ image: TileImage,
        in rect: CGRect,
        context: CGContext,
        sourceRect: CGRect? = nil
    ) {
        let imageRect: CGRect
        if let sourceRect {
            imageRect = scaledImageRect(
                imageSize: image.size,
                sourceRect: sourceRect,
                destinationRect: rect
            )
            context.saveGState()
            context.clip(to: rect)
        } else {
            imageRect = rect
        }

        #if canImport(UIKit)
        UIGraphicsPushContext(context)
        image.draw(in: imageRect)
        UIGraphicsPopContext()
        #elseif canImport(AppKit)
        let graphicsContext = NSGraphicsContext(cgContext: context, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        image.draw(in: imageRect)
        NSGraphicsContext.restoreGraphicsState()
        #endif

        if sourceRect != nil {
            context.restoreGState()
        }
    }

    /// The deepest level ``zoomLevel(for:tileWidth:)`` will report.
    ///
    /// Eight levels past the deepest `maximumZ` any provider here declares, so
    /// it cannot shorten a real map, and far enough below the width of an
    /// `Int` that `1 << zoom` in `draw` stays a positive tile count. That
    /// second part is the one that matters: at 64 the shift yields zero, and
    /// `SlippyTileMath.wrap(_:to:)` divides by it.
    static let maximumZoomLevel = 30

    /// Approximates a tile zoom level from a zoomScale (no public API for this).
    ///
    /// The level is `log2` of how many tiles span the world at this scale,
    /// rounded half *up* — so the scale exactly halfway between two levels
    /// draws the deeper one, and a level covers scales in
    /// `[2^(k-0.5), 2^(k+0.5))`. Doubling the scale adds exactly one level;
    /// doubling the tile width takes one away, which is the only way a
    /// display scale enters — this reads no `contentScaleFactor`, because a
    /// retina screen is served the same level as an `@2x` asset rather than a
    /// deeper level.
    ///
    /// `static` and not `private` for the same reason ``fetchPath`` is: it
    /// reads nothing but its arguments, and a wrong answer here is invisible —
    /// the map is uniformly blurry or fetches four times the tiles it needs,
    /// and nothing throws, logs or crashes.
    static func zoomLevel(for zoomScale: MKZoomScale, tileWidth: CGFloat) -> Int {
        let tilesAcrossWorld = MKMapSize.world.width / Double(tileWidth)
        let level = log2(tilesAcrossWorld) + floor(log2(Double(zoomScale)) + 0.5)
        // `Int(_:)` traps on a non-finite `Double`, and every degenerate input
        // reaches it as one: a zero, negative or NaN scale (or tile width)
        // makes `log2` return -infinity or NaN, and an infinite scale or a
        // zero width makes it +infinity. MapKit passes neither today, so this
        // is a guard against a future caller rather than a live crash — but
        // the trap it replaces is unconditional, and answering it with the
        // whole world (or the deepest level) is the only interpretation that
        // still draws something.
        guard level.isFinite else { return level > 0 ? Self.maximumZoomLevel : 0 }
        return min(Self.maximumZoomLevel, max(0, Int(level)))
    }
}

// MARK: Refreshing saved coverage past its age

nonisolated extension CachingTileOverlayRenderer {
    /// Puts `rects` behind the refresh of `key` already under way, or starts
    /// one for them unless a failed one is still backing off. See
    /// ``Refreshes``.
    private func joinOrStartRefresh(forKey key: String, showing rects: [MKMapRect]) -> Bool {
        let isOnline = cache.isOnline
        return refreshes.withLock { state in
            if var showing = state.underWay[key] {
                for rect in rects where !showing.contains(where: { MKMapRectEqualToRect($0, rect) }) {
                    showing.append(rect)
                }
                state.underWay[key] = showing
                return false
            }
            guard state.failures.mayAttempt(key, at: .now, isOnline: isOnline) else { return false }
            state.underWay[key] = rects
            return true
        }
    }

    /// Draws the fresh bytes a refresh brought over everything the saved copy
    /// was drawn on, or backs off the refresh that failed. The saved copy
    /// stays drawn either way.
    ///
    /// Everything means the tile's whole map rect, not only the rects in
    /// ``Refreshes/underWay``. Past the source's maximum zoom every screen tile
    /// is a crop of this one, and a crop drawn once the copy reached memory
    /// waited for nothing, so no list holds it. They all lie inside the tile
    /// at any zoom, so one rect reaches every one of them with nothing to
    /// record in the draw pass and nothing to grow across a long pan, and the
    /// draws it brings read the fresh bytes from memory. A rect outside the
    /// tile can only be one drawn past the edge of the world (see `draw`), and
    /// keeps its own redraw.
    ///
    /// Only `.failed` backs off: the server failed, or had asked through
    /// `Retry-After` to be left alone, and that deadline is the floor here as
    /// it is for any failure. A refresh the policy refused asked nobody, so
    /// nothing backs off. It is asked for again when its copy's memory entry
    /// next lapses, as stale coverage always was, or at once when the policy
    /// changes, since the change retires that entry.
    private func finishRefresh(
        _ disposition: TileLoadDisposition,
        forKey key: String,
        at fetchPath: MKTileOverlayPath
    ) async {
        // Read before the lock, since it takes the cache's.
        let serverDeadline = disposition == .failed ? tileOverlay.retryDeadline(at: fetchPath) : nil
        let showing = refreshes.withLock { state -> [MKMapRect] in
            if disposition == .loaded { state.failures.recordSuccess(key) }
            if disposition == .failed { state.failures.recordFailure(key, at: .now, notBefore: serverDeadline) }
            return state.underWay.removeValue(forKey: key) ?? []
        }
        guard disposition == .loaded else { return }
        failures.withLock { $0.recordSuccess(key) }
        let tile = fetchPath.mapRect
        await redraw([tile] + showing.filter { !tile.contains($0) }, forKey: key)
    }

    /// The refresh ``load(_:from:through:)`` leaves for saved coverage it came
    /// back with `.stale`, under the `.interactive` slot its request needs:
    /// the same request the load used to make before the copy was drawn, made
    /// after it.
    private static func refresh(
        _ path: MKTileOverlayPath,
        from overlay: TileOverlay,
        through gate: TileLoadGate
    ) async -> TileLoadDisposition {
        await underSlot(of: gate) { await overlay.refreshStaleTile(at: path) }
    }

    /// Runs a load's or a refresh's `work` under an `.interactive` slot, and
    /// gives the slot back once it is done.
    ///
    /// Nothing cancels either: each runs in an unstructured task nobody
    /// holds. One cancelled at the gate would have asked the server nothing,
    /// and is left to be asked for again, as a failed one is.
    private static func underSlot(
        of gate: TileLoadGate,
        _ work: () async -> TileLoadDisposition
    ) async -> TileLoadDisposition {
        do {
            try await gate.acquire(.interactive)
        } catch {
            return .failed
        }
        let disposition = await work()
        await gate.release(.interactive)
        return disposition
    }
}

#if DEBUG
nonisolated extension CachingTileOverlayRenderer {
    /// Test seam: the skip decision a draw pass makes and discards. Exposed
    /// rather than restated, so a test that loses the suppression check fails
    /// instead of agreeing with a copy of it.
    func mayAskForTile(at path: MKTileOverlayPath) -> Bool {
        mayAsk(for: path.cacheKey)
    }

    /// Test seam: how many tiles are being skipped, and for which of the two
    /// reasons — the distinction this renderer exists to keep straight.
    var skipCounts: (failed: Int, suppressed: Int) {
        (failures.withLock { $0.count }, suppressed.withLock { $0.count })
    }

    /// Test seam: refreshes of saved coverage under way, and how many have
    /// failed and are backing off — the third reason this renderer holds a
    /// tile back, and the one that leaves it drawn.
    var refreshCounts: (underWay: Int, failed: Int) {
        refreshes.withLock { ($0.underWay.count, $0.failures.count) }
    }

    /// Test seam: when the failed refresh of a tile may be asked for again.
    func refreshRetryTime(at path: MKTileOverlayPath) -> ContinuousClock.Instant? {
        refreshes.withLock { $0.failures.retryTime(for: path.cacheKey) }
    }

    /// Test seam: how many times a tile has asked MapKit to draw it again.
    /// A renderer outside a map view draws nothing, so this is the only
    /// trace a redraw leaves.
    func redrawCount(at path: MKTileOverlayPath) -> Int {
        redraws.withLock { $0[path.cacheKey]?.count ?? 0 }
    }

    /// Test seam: the rects a tile's latest redraw asked MapKit for, which is
    /// what says whether a screen tile drawn from it will be drawn again.
    func latestRedraw(at path: MKTileOverlayPath) -> [MKMapRect] {
        redraws.withLock { $0[path.cacheKey]?.latest ?? [] }
    }

    /// Test seam: one tile's worth of what `draw(_:zoomScale:in:)` does on a
    /// miss. Reaching that branch through the real pass costs a bitmap
    /// context and a screenful of grid arithmetic for the one call underneath.
    func loadTileForTesting(at path: MKTileOverlayPath) {
        loadTileIfNeeded(
            for: path,
            in: tileOverlay.boundingMapRect,
            overlay: tileOverlay,
            drewSomething: false
        )
    }
}
#endif

/// The sub-rectangle of a `depth`-levels-up ancestor that corresponds to `path`.
nonisolated func cropRect(depth: Int, path: MKTileOverlayPath, imageSize: CGSize) -> CGRect {
    let factor = 1 << depth
    let subWidth = imageSize.width / CGFloat(factor)
    let subHeight = imageSize.height / CGFloat(factor)
    return CGRect(
        x: CGFloat(path.x % factor) * subWidth,
        y: CGFloat(path.y % factor) * subHeight,
        width: subWidth,
        height: subHeight
    )
}

/// Positions the full ancestor image so `sourceRect` exactly fills the
/// destination; the renderer clips to `destinationRect` before drawing it.
nonisolated func scaledImageRect(
    imageSize: CGSize,
    sourceRect: CGRect,
    destinationRect: CGRect
) -> CGRect {
    let scaleX = destinationRect.width / sourceRect.width
    let scaleY = destinationRect.height / sourceRect.height
    return CGRect(
        x: destinationRect.minX - sourceRect.minX * scaleX,
        y: destinationRect.minY - sourceRect.minY * scaleY,
        width: imageSize.width * scaleX,
        height: imageSize.height * scaleY
    )
}
