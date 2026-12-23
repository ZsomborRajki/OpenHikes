//
//  VectorTileArchives.swift
//  OpenHikes
//
//  The archives the vector providers are drawn from now, and the reading of the
//  tile server's manifest that moves them. A launch draws from the newer of the
//  bundled manifest and the newest one this device has read.
//
//  A drawn tile's cache key names neither its archives, its language nor its
//  style (``VectorTileDrawing``). So the three are kept on disk with the time
//  they last changed (``Kept/since``), and a tile drawn before then is drawn
//  again, its saved copy on screen until that lands.
//
//  The record is written at launch, not at the next read of the manifest: a
//  device offline or in Low Data Mode never makes one, and every launch until
//  then would draw everything again.
//

import Foundation
import os
import Synchronization

protocol VectorTileManifestServing: Sendable {
    /// `@concurrent`, so the read is off the main actor whoever asks.
    @concurrent
    func manifest() async throws -> VectorTileArchiveManifest
}

/// The OpenHikes tile server's manifest, `manifest.json` at its root.
nonisolated struct VectorTileManifestServer: VectorTileManifestServing {
    let root: URL

    enum Failure: Error {
        case status(Int)
    }

    @concurrent
    func manifest() async throws -> VectorTileArchiveManifest {
        var request = URLRequest(
            url: root.appending(path: "manifest.json"),
            cachePolicy: .reloadRevalidatingCacheData,
            timeoutInterval: VectorTileClient.requestTimeout
        )
        request.setValue(TileCache.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == Self.httpOK else { throw Failure.status(status) }
        return try JSONDecoder().decode(VectorTileArchiveManifest.self, from: data)
    }

    private static let httpOK = 200
}

nonisolated final class VectorTileArchives: Sendable {
    // swiftlint:disable:next force_unwrapping
    static let server = URL(string: "https://tiles.openhikes.app/")!
    /// How long after a read the app's coming to the front reads nothing.
    static let readInterval: Duration = .seconds(3600)
    /// How long after a read a retired archive does not have it read again: a
    /// manifest that still names the archive is not mended by asking at once.
    static let retiredReadInterval: Duration = .seconds(60)

    /// What a device keeps on disk: the newest manifest it has read, and what
    /// it has drawn from and how, since when.
    struct Kept: Codable, Equatable, Sendable {
        var manifest: VectorTileArchiveManifest
        /// What this build draws by it.
        var source: VectorTileSource
        var since: Date
        var language: String
        /// ``VectorTileDrawing/current`` as it was then, or `nil` in a record
        /// from a build that did not keep it.
        var drawing: String? = VectorTileDrawing.current

        static func read(from file: URL) -> Self? {
            guard let data = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(Self.self, from: data)
        }

        /// Whether this is in `file` now. A write that fails leaves what was
        /// there.
        func write(to file: URL) -> Bool {
            do {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try JSONEncoder().encode(self).write(to: file, options: .atomic)
                return true
            } catch {
                let reason = String(describing: error)
                VectorTileArchives.logger.error("Keeping the tile archives: \(reason, privacy: .public)")
                return false
            }
        }
    }

    private struct State {
        var source: VectorTileSource
        var manifest: VectorTileArchiveManifest?
        var since: Date
        /// What is on disk: only ever a record a write has put there, or read
        /// there. A failed write is not taken as made, or a switch back to the
        /// language before would find the old record and take every tile drawn
        /// since for current.
        var written: Kept?
        var reading: Task<Void, Never>?
        var lastRead: ContinuousClock.Instant?
        /// Whether the last read due could not be made, or failed.
        var lastReadFailed = false
    }

    private static let logger = Logger(subsystem: "OpenHikes", category: "VectorTiles")
    /// The app's language, which holds for the launch. Every drawing takes it
    /// from here, the downloaded countries' too.
    let language: String
    private let drawing: String
    private let providerIDs: Set<String>
    private let state: Mutex<State>
    /// Held across a write of `file`, so two writes cannot land in the other
    /// order from the one `State/written` records. Never taken under `state`.
    private let keeping = Mutex(())
    private let server: URL
    private let manifests: (any VectorTileManifestServing)?
    private let file: URL?
    private let mayAsk: @Sendable () -> Bool
    private let now: @Sendable () -> ContinuousClock.Instant
    private let didMove: @Sendable () -> Void

    private init(
        source: VectorTileSource,
        providerIDs: Set<String>,
        since: Date,
        manifest: VectorTileArchiveManifest?,
        written: Kept?,
        language: String,
        drawing: String,
        server: URL,
        manifests: (any VectorTileManifestServing)?,
        file: URL?,
        mayAsk: @escaping @Sendable () -> Bool,
        now: @escaping @Sendable () -> ContinuousClock.Instant,
        didMove: @escaping @Sendable () -> Void
    ) {
        state = Mutex(State(source: source, manifest: manifest, since: since, written: written))
        self.providerIDs = providerIDs
        self.language = language
        self.drawing = drawing
        self.server = server
        self.manifests = manifests
        self.file = file
        self.mayAsk = mayAsk
        self.now = now
        self.didMove = didMove
    }

    /// `providerIDs` drawn from `source`, until a read of `manifests` moves
    /// them. Keeps nothing on disk.
    convenience init(
        source: VectorTileSource,
        providerIDs: Set<String>,
        language: String = VectorTileLabels.appLanguage,
        server: URL = VectorTileArchives.server,
        manifests: (any VectorTileManifestServing)? = nil,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        didMove: @escaping @Sendable () -> Void = { /* no-op default */ }
    ) {
        self.init(
            source: source,
            providerIDs: providerIDs,
            since: .distantPast,
            manifest: nil,
            written: nil,
            language: language,
            drawing: VectorTileDrawing.current,
            server: server,
            manifests: manifests,
            file: nil,
            mayAsk: { true },
            now: now,
            didMove: didMove
        )
    }

    /// What a launch draws `providerIDs` from, or `nil` where neither the
    /// bundled manifest nor the one kept in `file` names a basemap this build
    /// draws.
    ///
    /// - Parameters:
    ///   - mayAsk: whether the network may be asked now.
    ///   - now: the clock the read intervals run on.
    ///   - didMove: told after a read moved the source, off the main actor.
    ///   - date: the launch, and the time of the move if it makes one.
    convenience init?(
        providerIDs: Set<String>,
        bundled: VectorTileArchiveManifest,
        manifests: (any VectorTileManifestServing)?,
        file: URL?,
        language: String = VectorTileLabels.appLanguage,
        drawing: String = VectorTileDrawing.current,
        server: URL = VectorTileArchives.server,
        mayAsk: @escaping @Sendable () -> Bool = { true },
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        didMove: @escaping @Sendable () -> Void = { /* no-op default */ },
        launchedAt date: Date = Date()
    ) {
        let kept = file.flatMap(Kept.read(from:))
        guard let start = Self.start(
            bundled: bundled, kept: kept, server: server, language: language, at: date, drawing: drawing
        ) else { return nil }
        self.init(
            source: start.source,
            providerIDs: providerIDs,
            since: start.since,
            manifest: start.manifest,
            written: kept,
            language: language,
            drawing: drawing,
            server: server,
            manifests: manifests,
            file: file,
            mayAsk: mayAsk,
            now: now,
            didMove: didMove
        )
        keep()
    }

    /// The app's, or `nil` in a suite, which reaches no tile server unless it
    /// is the App Store frames' (``AppLaunchEnvironment/asksTileServer``).
    static func forThisLaunch() -> VectorTileArchives? {
        guard !AppLaunchEnvironment.isRunningTests || AppLaunchEnvironment.asksTileServer,
              let bundled = VectorTileArchiveManifest.bundled else { return nil }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return VectorTileArchives(
            providerIDs: TileProvider.vectorProviderIDs,
            bundled: bundled,
            manifests: VectorTileManifestServer(root: server),
            file: support.appending(path: "VectorTileArchives.json"),
            mayAsk: {
                TileNetworkPolicy.decide(.interactive, conditions: TileCache.shared.networkConditions).isAllowed
            },
            didMove: { TileCache.shared.notifyInteractiveFetchUnblocked() }
        )
    }

    /// What a launch draws from: the kept manifest where it is at least as new
    /// as the bundled one and names something this build draws. It moved at
    /// `date` unless nothing changed. A kept time later than `date` was written
    /// before the clock was set back, and would turn away every tile drawn
    /// until the clock caught up with it, so it becomes `date`.
    static func start(
        bundled: VectorTileArchiveManifest,
        kept: Kept?,
        server: URL,
        language: String,
        at date: Date,
        drawing: String = VectorTileDrawing.current
    ) -> Kept? {
        let manifest = if let kept, kept.manifest.revision >= bundled.revision,
                          kept.manifest.source(on: server) != nil {
            kept.manifest
        } else {
            bundled
        }
        guard let source = manifest.source(on: server) else { return nil }
        let since = if let kept, kept.source == source, kept.language == language, kept.drawing == drawing,
                       kept.since <= date {
            kept.since
        } else {
            date
        }
        return Kept(manifest: manifest, source: source, since: since, language: language, drawing: drawing)
    }

    func source(for providerID: String) -> VectorTileSource? {
        providerIDs.contains(providerID) ? state.withLock { $0.source } : nil
    }

    /// Whether a copy stored at `storedAt` was drawn before the last move. One
    /// stored later than `now` was drawn before the clock was set back, from
    /// archives nobody can name, so it is drawn again too. Asked in the map's
    /// draw pass, so it writes nothing down.
    func redraws(_ key: String, drawnAt storedAt: Date, now: Date = Date()) -> Bool {
        guard let named = TileCacheKey.named(key), providerIDs.contains(named.providerID) else { return false }
        return state.withLock { state in
            // A move later than now is moved to now, once: taking the earlier
            // of the two at every ask would follow the clock and turn every new
            // copy away.
            if state.since > now { state.since = now }
            return state.since > storedAt || storedAt > now
        }
    }

    /// Reads the manifest unless it was read within ``readInterval``: for the
    /// app coming to the front, which does not wait for it.
    @discardableResult func refresh() -> Task<Void, Never>? {
        read(unlessReadWithin: Self.readInterval)
    }

    /// Whether the last read of the manifest could not be made, or failed. A
    /// tile whose archive is gone is then the server failing, rather than an
    /// archive with no successor.
    var lastReadFailed: Bool {
        state.withLock { $0.lastReadFailed }
    }

    /// Whether `providerID` is drawn from something other than `source`, which
    /// the server has answered is gone. Reads the manifest again to tell,
    /// unless it was read within ``retiredReadInterval``.
    func moved(from source: VectorTileSource, for providerID: String) async -> Bool {
        if self.source(for: providerID) != source { return true }
        await read(unlessReadWithin: Self.retiredReadInterval)?.value
        return self.source(for: providerID) != source
    }

    /// Moves every provider to what `manifest` names, where it is at least as
    /// new as the current one and names a basemap this build draws.
    func adopt(_ manifest: VectorTileArchiveManifest) {
        guard let source = manifest.source(on: server) else {
            Self.logger.error("Tile server manifest \(manifest.revision) names nothing this build draws")
            return
        }
        let date = Date()
        let moved = state.withLock { state -> Bool in
            if let current = state.manifest, manifest.revision < current.revision { return false }
            let moved = state.source != source
            if moved {
                state.source = source
                state.since = date
            }
            state.manifest = manifest
            return moved
        }
        keep()
        if moved { didMove() }
    }

    /// Writes what the providers are drawn from to `file`, unless it is there
    /// already. Synchronous, so never asked on the main actor after the launch.
    private func keep() {
        guard let file else { return }
        keeping.withLock { _ in
            let unwritten = state.withLock { state -> Kept? in
                guard let manifest = state.manifest, let source = manifest.source(on: server) else { return nil }
                let kept = Kept(
                    manifest: manifest, source: source, since: state.since, language: language, drawing: drawing
                )
                return kept == state.written ? nil : kept
            }
            guard let unwritten, unwritten.write(to: file) else { return }
            state.withLock { $0.written = unwritten }
        }
    }

    /// The read under way, joined, or one started unless the last ended within
    /// `interval`.
    private func read(unlessReadWithin interval: Duration) -> Task<Void, Never>? {
        guard manifests != nil else { return nil }
        let instant = now()
        return state.withLock { state in
            if let reading = state.reading { return reading }
            if let last = state.lastRead, instant - last < interval { return nil }
            let task = Task { [weak self] in
                guard let self else { return }
                await readManifest()
            }
            state.reading = task
            return task
        }
    }

    /// `@concurrent`, so that the writes are never the main actor's, which the
    /// app's coming to the front asks from.
    @concurrent
    private func readManifest() async {
        // A write that failed before goes first, whatever the read comes to: a
        // device offline makes none.
        keep()
        // A refused read was not made, so the next reason to read asks again.
        let asked = mayAsk()
        var failed = true
        if asked, let manifests {
            do {
                adopt(try await manifests.manifest())
                failed = false
            } catch {
                let reason = String(describing: error)
                Self.logger.error("Reading the tile server's manifest: \(reason, privacy: .public)")
            }
        }
        let instant = now()
        state.withLock { state in
            state.reading = nil
            state.lastReadFailed = failed
            if asked { state.lastRead = instant }
        }
    }
}
