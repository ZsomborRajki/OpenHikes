//
//  VectorTileArchives.swift
//  OpenHikes
//
//  The archives the vector providers are drawn from now, which the tile server's
//  manifest moves (``TileServerManifestReader``). A launch draws from the newer
//  of the bundled manifest and the newest one the map has kept.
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

nonisolated final class VectorTileArchives: Sendable {
    static let server = URL(string: "https://tiles.openhikes.app/")!
    /// Whether the map may ask the network now, which the relief asks by too.
    static let mayAsk: @Sendable () -> Bool = {
        TileNetworkPolicy.decide(.interactive, conditions: TileCache.shared.networkConditions).isAllowed
    }

    /// What a device keeps on disk: the newest manifest the map has taken, and
    /// what it has drawn from and how, since when.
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
    private let manifests: TileServerManifestReader?
    private let file: URL?
    private let mayAsk: @Sendable () -> Bool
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
        manifests: TileServerManifestReader?,
        file: URL?,
        mayAsk: @escaping @Sendable () -> Bool,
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
        self.didMove = didMove
    }

    /// `providerIDs` drawn from `source`, until a read of `manifests` moves
    /// them. Keeps nothing on disk.
    convenience init(
        source: VectorTileSource,
        providerIDs: Set<String>,
        language: String = VectorTileLabels.appLanguage,
        server: URL = VectorTileArchives.server,
        manifests: TileServerManifestReader? = nil,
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
            didMove: didMove
        )
    }

    /// What a launch draws `providerIDs` from, or `nil` where neither the
    /// bundled manifest nor the one kept in `file` names a basemap this build
    /// draws.
    ///
    /// - Parameters:
    ///   - mayAsk: whether the network may be asked now.
    ///   - didMove: told after a read moved the source, off the main actor.
    ///   - date: the launch, and the time of the move if it makes one.
    convenience init?(
        providerIDs: Set<String>,
        bundled: VectorTileArchiveManifest,
        manifests: TileServerManifestReader?,
        file: URL?,
        language: String = VectorTileLabels.appLanguage,
        drawing: String = VectorTileDrawing.current,
        server: URL = VectorTileArchives.server,
        mayAsk: @escaping @Sendable () -> Bool = { true },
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
            didMove: didMove
        )
        keep()
    }

    /// The app's, or `nil` in a suite, which reaches no tile server unless it
    /// is the App Store frames'
    /// (``AppLaunchEnvironment/Configuration/asksTileServer``).
    static func forThisLaunch() -> VectorTileArchives? {
        guard !AppLaunchEnvironment.isRunningTests || AppLaunchEnvironment.launch.asksTileServer,
              let bundled = TileServerManifest.bundled else { return nil }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return VectorTileArchives(
            providerIDs: TileProvider.vectorProviderIDs,
            bundled: bundled.map,
            manifests: .live,
            file: support.appending(path: "VectorTileArchives.json"),
            mayAsk: mayAsk,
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

    /// Has the manifest read if that is due, for the app coming to the front,
    /// which does not wait for it.
    @discardableResult func refresh() -> Task<Void, Never>? {
        read(unlessReadWithin: TileServerManifestReader.readInterval)
    }

    /// Whether the last read of the manifest could not be made, or failed. A
    /// tile whose archive is gone is then the server failing, rather than an
    /// archive with no successor.
    var lastReadFailed: Bool { manifests?.lastReadFailed ?? false }

    /// Whether `providerID` is drawn from something other than `source`, which
    /// the server has answered is gone. Has the manifest read again to tell, if
    /// that is due.
    func moved(from source: VectorTileSource, for providerID: String) async -> Bool {
        if self.source(for: providerID) != source { return true }
        await read(unlessReadWithin: TileServerManifestReader.retiredReadInterval)?.value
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

    /// Has `manifests` read if that is due, and takes the newest one the server
    /// has given, whoever had it read. In a task of its own, so that a tile load
    /// that is cancelled still waits for the answer it goes by.
    private func read(unlessReadWithin interval: Duration) -> Task<Void, Never>? {
        guard let manifests else { return nil }
        return Task {
            // A write that failed before goes first, whatever the read comes
            // to: a device offline makes none.
            keep()
            await manifests.read(unlessReadWithin: interval, mayAsk: mayAsk)
            if let served = manifests.served { adopt(served.map) }
        }
    }
}
