//
//  CachingTileOverlayRenderer.swift
//  OpenHikes
//
//  Draws map tiles from the cache, and a crop of a wider tile while the right
//  one loads, where MKTileOverlayRenderer blanks and flickers on a hard zoom.
//
//  Adapted from stadiamaps/mapkit-caching-tile-overlay.
//

import MapKit
import os
import Synchronization

// Why loads go through a gate: every missed tile is a `Task` of its own, and a
// zoom-to-fit over a new route misses dozens at once, enough to fill Swift's
// cooperative pool with blocking file work and freeze the map
// (``TileLoadGate``).
//
// Only a request takes a slot. A server can hold one for its whole timeout, so
// a tile on disk, however old, is read and drawn first, and refreshed behind
// the drawn copy.

/// `@unchecked Sendable` only because MapKit does not declare
/// `MKOverlayRenderer` as one: every stored property below is `Sendable` on its
/// own. Loads run off the main thread, and `setNeedsDisplay` needs it, so every
/// call hops there.
nonisolated final class CachingTileOverlayRenderer: MKOverlayRenderer, TileCacheObserver, @unchecked Sendable {
    private struct Fallback {
        let image: TileImage
        let sourceRect: CGRect
    }

    private static let logger = Logger(subsystem: "OpenHikes", category: "TileRenderer")

    /// How many zoom levels to walk up for a tile to crop.
    private let maxFallbackDepth = 8

    /// Tiles being fetched, each with the screen rects waiting on it. Sixteen
    /// screen tiles at z21 can want one z19 tile, and only the first asks.
    /// Redrawing the asker's rect alone would leave the other fifteen blank.
    private let inFlight = Mutex([String: [MKMapRect]]())

    /// Tiles whose request failed, and when each may be asked for again. The
    /// skip stops a request per draw, and its end lets a passing server error
    /// heal. A load ``TileNetworkPolicy`` refused is not here but in
    /// ``suppressed``.
    private let failures = Mutex(TileFailureLog())

    /// Tiles the network policy refused that are not on disk either. Skipped
    /// with no expiry, or every draw would spend a task and two disk lookups on
    /// each. Only the policy can release one, since nothing else fetches a tile.
    private let suppressed = Mutex(Set<String>())

    /// Past this many, all are dropped at once, which costs one more pass of
    /// misses and never a wrong tile.
    private static let maximumSuppressedTiles = 1024

    /// Saved coverage being refreshed behind its drawn copy, and the refreshes
    /// that failed. Under one lock, so two loads that read the same copy cannot
    /// both start a refresh, and one that finishes has recorded its outcome
    /// before the next may start.
    private struct Refreshes {
        /// Keys whose refresh is under way, with the rects drawn from the saved
        /// copy meanwhile. The copy's memory entry can lapse while a refresh
        /// waits for a slot, and the load that reads it back joins the refresh
        /// here. A rect that found the copy in memory is not listed; see
        /// ``CachingTileOverlayRenderer/finishRefresh(_:forKey:at:)``.
        var underWay: [String: [MKMapRect]] = [:]
        /// Refreshes that failed, and when each may be asked for again.
        ///
        /// Not ``CachingTileOverlayRenderer/failures``, which skips the whole
        /// tile: the saved copy must stay drawable while its refresh backs off.
        /// Each waits at least the copy's recheck interval, because the copy's
        /// memory entry can lapse moments after the refresh fails, and the next
        /// draw would ask again. No retry wake is armed: a redraw would only
        /// paint the copy.
        var failures = TileFailureLog(
            policy: TileRetryPolicy(delays: [.seconds(TileCache.staleCoverageRecheckInterval)])
        )
    }

    private let refreshes = Mutex(Refreshes())

    /// See ``lookForStandIn(at:showing:in:)``.
    private let standIns = Mutex(TileStandInSearches())

    #if DEBUG
    /// Redraws asked for, by tile, and the rects of the latest; see
    /// ``redrawCount(at:)`` and ``latestRedraw(at:)``.
    private let redraws = Mutex([String: (count: Int, latest: [MKMapRect])]())
    #endif

    /// The pending redraw for a backoff that ends, and when it fires. One at a
    /// time: a redraw retries every tile that has come due, so the earliest
    /// deadline covers all of them.
    private struct RetryWake {
        var task: Task<Void, Never>?
        var dueAt: ContinuousClock.Instant?
    }

    private let retryWake = Mutex(RetryWake())

    private let tileOverlay: TileOverlay

    /// The overlay's cache, never `TileCache.shared`: a test hands the overlay
    /// one of its own.
    private var cache: TileCache { tileOverlay.cache }

    /// Where a load that may need a request waits for a slot. A test hands over
    /// its own, because the shared one is live in the host app.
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

    /// `TileCacheObserver`: the network policy allows interactive requests
    /// again. Every failure was recorded against a network that no longer
    /// applies, so all are forgotten, failed refreshes too. The cache retires
    /// stale copies' memory entries on the same transition, so the redraw reads
    /// them back and asks for each refresh again.
    func tileCacheDidUnblockInteractiveFetches() {
        let clearedCount = failures.withLock { $0.removeAll() }
            + refreshes.withLock { $0.failures.removeAll() }
        suppressed.withLock { $0.removeAll() }
        standIns.withLock { $0.forgetAbsent() }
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

    /// Arranges a redraw for when the soonest failed tile comes due, so a hole
    /// heals on a map nobody is moving.
    ///
    /// Called after every draw as well as after a failure. The wake clears
    /// itself when it fires, and the draw it brings may record no new failure,
    /// which would leave a tile deeper in its backoff with no timer behind it.
    private func scheduleRetryWake() {
        // Offline, every failed tile is held until the reconnect clears the
        // log, so there is nothing for a timer to release.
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
        let zoom = Self.zoomLevel(for: zoomScale, tileWidth: overlay.tileSize.width)
        // A tile's side at the level drawn, so the columns and rows walked
        // below are on the grid each path names.
        let tileMapSize = SlippyTileMath.mapRect(z: zoom, x: 0, y: 0).width
        // Nothing at all past the overlay's floor. Every base map leaves
        // `minimumZ` at MKTileOverlay's zero today.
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
        var drawn: [MKTileOverlayPath] = []
        drawn.reserveCapacity(columns.count * rows.count)
        // Asked once a pass, and only by a pass that misses.
        lazy var drawsStandIns = overlay.drawsStandIns

        for x in columns {
            for y in rows {
                let tileRect = SlippyTileMath.mapRect(z: zoom, x: x, y: y)
                // MapKit hands out columns and rows outside the grid when the
                // map runs round the world or near the poles, and a server
                // rejects such a path.
                let path = MKTileOverlayPath(
                    x: SlippyTileMath.wrap(x, to: tileCount),
                    y: SlippyTileMath.clamp(y, to: tileCount),
                    z: zoom,
                    contentScaleFactor: contentScaleFactor
                )
                let drawRect = rect(for: tileRect)
                drawn.append(path)

                if let image = overlay.cachedImage(at: path) {
                    drawImage(image, in: drawRect, context: context)
                    overlay.offerTileDrawnFromMemory(at: path)
                } else {
                    let fallback = fallback(for: path, in: overlay, standingIn: drawsStandIns)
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
                    if drawsStandIns, overlay.standInImage(at: overlay.source(of: path)) == nil {
                        lookForStandIn(at: path, showing: [tileRect], in: overlay)
                    }
                }
            }
        }

        // Missed ones too: a memory tier smaller than the view evicts tiles on
        // screen to load the ones it missed, without end. See
        // `TileMemoryBudget.swift`.
        overlay.noteDrawn(drawn)

        // A tile skipped above for its backoff has no wake-up of its own, so
        // one is armed here, once a pass.
        scheduleRetryWake()
    }

    /// The columns, or rows, of tiles `size` wide that a draw rect spanning
    /// `start` to `end` covers.
    ///
    /// MapKit aligns draw rects to tile edges, so `end` is the first edge of
    /// the next tile, which is not the rect's to draw: rounding `end` down
    /// would load a column and a row too many. A span with no width still
    /// covers the tile it sits in, because a reversed range traps.
    private static func tiles(from start: Double, to end: Double, size: Double) -> ClosedRange<Int> {
        let first = Int(floor(start / size))
        return first...max(first, Int(ceil(end / size)) - 1)
    }

    // MARK: Loading

    /// The tile to fetch for a path the draw missed, or `nil` when there is
    /// nothing to fetch.
    ///
    /// Past the source's maximum zoom that is the deepest real ancestor, filed
    /// under its own key, so `draw`'s lookup of the screen path misses on every
    /// pass. An ancestor already in memory must answer `nil`: a load of it
    /// would succeed, redraw, miss and load again, for as long as the map stays
    /// overzoomed.
    static func fetchPath(
        drawing path: MKTileOverlayPath,
        maximumZ: Int,
        isCached: (MKTileOverlayPath) -> Bool
    ) -> MKTileOverlayPath? {
        guard path.z > maximumZ else { return path }
        let ancestor = path.ancestor(atZoom: maximumZ)
        return isCached(ancestor) ? nil : ancestor
    }

    /// Whether this pass should ask for `key`: not while a failed one backs off
    /// (``failures``), nor one the policy refused (``suppressed``).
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
            // Nothing to fetch, but this pass may have drawn nothing: a
            // sibling's load of the shared ancestor can land after the fallback
            // lookup above. Asking the fallback again first keeps this from
            // redrawing in a loop.
            if !drewSomething, fallback(for: path, in: overlay) != nil {
                Task { @MainActor [weak self] in self?.setNeedsDisplay(tileRect) }
            }
            return
        }

        let key = fetchPath.cacheKey

        guard mayAsk(for: key) else { return }

        let isNew = inFlight.withLock { pending -> Bool in
            guard pending[key] == nil else {
                // A stalled fetch can be drawn over more than once. Listing a
                // rect once keeps this no longer than the screen.
                if pending[key]?.contains(where: { MKMapRectEqualToRect($0, tileRect) }) == false {
                    pending[key]?.append(tileRect)
                }
                return false
            }
            pending[key] = [tileRect]
            return true
        }
        guard isNew else { return }

        // Deliberately not @MainActor: a load that finds its tile offers it to
        // AutoSaveTileStore, which can move a file on this executor. Saved
        // coverage past its age comes back `.stale`; `finishLoad` draws it and
        // says whether this load refreshes it.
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

    /// Draws or records what a load came to, for every rect waiting on it.
    /// `true` only where a refresh is to follow: saved coverage past its age
    /// whose refresh is neither under way nor backing off.
    private func finishLoad(
        _ disposition: TileLoadDisposition,
        forKey key: String,
        in tileRect: MKMapRect,
        at fetchPath: MKTileOverlayPath
    ) async -> Bool {
        let waiting = inFlight.withLock { $0.removeValue(forKey: key) ?? [tileRect] }
        switch disposition {
        case .loaded:
            failures.withLock { $0.recordSuccess(key) }
            // The asker's rect, and any overzoomed sibling's that waited on it.
            await redraw(waiting, forKey: key)
            return false
        case .stale:
            // Neither failure log is touched: no server was asked, and clearing
            // a backoff would undo the one a failed refresh is waiting out.
            let startsRefresh = joinOrStartRefresh(forKey: key, showing: waiting)
            await redraw(waiting, forKey: key)
            return startsRefresh
        case .failed:
            // No redraw here, which would make a request per draw: the retry
            // rides the wake-up. A server's `Retry-After` is a floor under the
            // backoff, read before the lock because it takes the cache's.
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
            // No server was asked, so there is no backoff: the cache observer
            // clears these when the policy changes.
            suppressed.withLock { keys in
                if keys.count >= Self.maximumSuppressedTiles { keys.removeAll() }
                keys.insert(key)
            }
        }
        // Reached with no tile. The signal may have gone since the draw that
        // asked, and nothing else would draw here until the map is moved.
        if tileOverlay.drawsStandIns { lookForStandIn(at: fetchPath, showing: waiting, in: tileOverlay) }
        return false
    }

    /// Asks MapKit to draw `rects` again, on the main thread `setNeedsDisplay`
    /// needs. `key` is what the test seam counts by.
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

    /// Loads a tile the draw pass missed: from the disk with no slot, and
    /// otherwise under one. Saved coverage past its age comes back `.stale`,
    /// drawn as it is and refreshed by ``refresh(_:from:through:)``. The load
    /// under the slot asks the disk again, since another load may have saved the
    /// tile while it waited.
    private static func load(
        _ path: MKTileOverlayPath,
        from overlay: TileOverlay,
        through gate: TileLoadGate
    ) async -> TileLoadDisposition {
        if let stored = await overlay.loadStoredTile(at: path) { return stored }
        return await underSlot(of: gate) { await overlay.cacheTile(at: path) }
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

    static let maximumZoomLevel = SlippyTileMath.maximumZoom

    /// The tile zoom level drawn at `zoomScale`. `static` and not `private` so
    /// a test can hold it: a wrong answer here is invisible.
    static func zoomLevel(for zoomScale: MKZoomScale, tileWidth: CGFloat) -> Int {
        SlippyTileMath.zoom(forScale: Double(zoomScale), tileWidth: Double(tileWidth))
    }
}

// MARK: What is drawn where a tile is missing

nonisolated extension CachingTileOverlayRenderer {
    /// The nearest cached wider tile, and the part of it that covers `path`,
    /// with no cropped image allocated. Where `standingIn`, the same ground in
    /// the map's other colors first, and at each level beside the map's own.
    private func fallback(
        for path: MKTileOverlayPath,
        in overlay: TileOverlay,
        standingIn: Bool = false
    ) -> Fallback? {
        if standingIn, let image = overlay.standInImage(at: path) {
            return Fallback(image: image, sourceRect: CGRect(origin: .zero, size: image.size))
        }
        var ancestor = path
        for depth in 1...maxFallbackDepth where ancestor.z > 0 {
            ancestor = ancestor.parent
            if let image = overlay.cachedImage(at: ancestor)
                ?? (standingIn ? overlay.standInImage(at: ancestor) : nil) {
                return Fallback(
                    image: image,
                    sourceRect: cropRect(depth: depth, path: path, imageSize: image.size)
                )
            }
        }
        return nil
    }

    /// Finds the stand-in for `path`, in memory or on the disk, and draws
    /// `rects` again with it.
    ///
    /// Apart from the tile's own load, and with no slot: that load waits behind
    /// requests that may be stalled, and is not repeated once refused, while
    /// memory may let the stand-in go.
    private func lookForStandIn(
        at path: MKTileOverlayPath,
        showing rects: [MKMapRect],
        in overlay: TileOverlay
    ) {
        let source = overlay.source(of: path)
        guard overlay.cachedImage(at: source) == nil else { return }
        let key = source.cacheKey
        guard standIns.withLock({ $0.begin(key, showing: rects) }) else { return }
        Task { [weak self] in
            let found = await overlay.loadStandIn(at: source)
            guard let self else { return }
            await redraw(standIns.withLock { $0.end(key, found: found) }, forKey: key)
        }
    }
}

// MARK: Refreshing saved coverage past its age

nonisolated extension CachingTileOverlayRenderer {
    /// Puts `rects` behind the refresh of `key` already under way, or starts
    /// one for them unless a failed one is still backing off.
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
    /// was drawn on, or backs off the refresh that failed. The saved copy stays
    /// drawn either way.
    ///
    /// The tile's whole map rect is redrawn, not only the rects in
    /// ``Refreshes/underWay``: past the source's maximum zoom a screen tile is
    /// a crop of this one, and a crop made from memory is on no list. A rect
    /// outside the tile is one drawn past the edge of the world (see `draw`),
    /// and keeps its own redraw.
    ///
    /// Only `.failed` backs off. A refresh the policy refused asked nobody, and
    /// is asked for again when its copy's memory entry lapses.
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

    /// The refresh of saved coverage that ``load(_:from:through:)`` came back
    /// with `.stale`, under a slot.
    private static func refresh(
        _ path: MKTileOverlayPath,
        from overlay: TileOverlay,
        through gate: TileLoadGate
    ) async -> TileLoadDisposition {
        await underSlot(of: gate) { await overlay.refreshStaleTile(at: path) }
    }

    /// Runs `work` under a slot. Nothing cancels a load or a
    /// refresh: each runs in a task nobody holds. One cancelled at the gate
    /// would count as failed.
    private static func underSlot(
        of gate: TileLoadGate,
        _ work: () async -> TileLoadDisposition
    ) async -> TileLoadDisposition {
        do {
            try await gate.acquire()
        } catch {
            return .failed
        }
        let disposition = await work()
        await gate.release()
        return disposition
    }
}

#if DEBUG
nonisolated extension CachingTileOverlayRenderer {
    /// Test seam: the skip decision a draw pass makes and discards.
    func mayAskForTile(at path: MKTileOverlayPath) -> Bool {
        mayAsk(for: path.cacheKey)
    }

    /// Test seam: how many tiles are being skipped, by reason.
    var skipCounts: (failed: Int, suppressed: Int) {
        (failures.withLock { $0.count }, suppressed.withLock { $0.count })
    }

    /// Test seam: stand-ins looked for and not found.
    var absentStandInCount: Int { standIns.withLock { $0.absentCount } }

    /// Test seam: refreshes under way, and failed ones backing off.
    var refreshCounts: (underWay: Int, failed: Int) {
        refreshes.withLock { ($0.underWay.count, $0.failures.count) }
    }

    /// Test seam: when the failed refresh of a tile may be asked for again.
    func refreshRetryTime(at path: MKTileOverlayPath) -> ContinuousClock.Instant? {
        refreshes.withLock { $0.failures.retryTime(for: path.cacheKey) }
    }

    /// Test seam: how many times a tile has asked MapKit to draw it again, the
    /// only trace a redraw leaves outside a map view.
    func redrawCount(at path: MKTileOverlayPath) -> Int {
        redraws.withLock { $0[path.cacheKey]?.count ?? 0 }
    }

    /// Test seam: the rects a tile's latest redraw asked MapKit for.
    func latestRedraw(at path: MKTileOverlayPath) -> [MKMapRect] {
        redraws.withLock { $0[path.cacheKey]?.latest ?? [] }
    }

    /// Test seam: what `draw(_:zoomScale:in:)` does for one missed tile.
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
