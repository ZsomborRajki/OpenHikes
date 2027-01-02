//
//  VectorTileArchives.swift
//  OpenHikes
//
//  The archives the vector providers are drawn from now, which the tile server's
//  manifest moves (``TileServerManifestReader``). A launch draws from the newer
//  of the bundled manifest and the newest one the map has kept.
//
//  A drawn tile's cache key names neither its archives, its language, the unit
//  of its heights nor its style (``VectorTileDrawing``). So the four are kept on
//  disk with the time they last changed (``Kept/since``), and a tile drawn
//  before then is drawn again, its saved copy on screen until that lands.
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
        /// What the heights are in, or `nil` in a record from a build that did
        /// not keep it. That one is taken to agree, or every device would draw
        /// its whole map again for the few that changed their unit.
        var unit: ReliefContours.Unit?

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
                VectorTileArchives.logger.error(
                    "Keeping the tile archives: \(error.publicLogText, privacy: .public)"
                )
                return false
            }
        }
    }

    private struct State {
        var source: VectorTileSource
        var manifest: VectorTileArchiveManifest?
        var since: Date
        var locale: Locale
        /// What is on disk: only ever a record a write has put there, or read
        /// there. A failed write is not taken as made, or a switch back to the
        /// language before would find the old record and take every tile drawn
        /// since for current.
        var written: Kept?
    }

    private static let logger = Logger(subsystem: "OpenHikes", category: "VectorTiles")
    /// The app's language, which holds for the launch.
    private let language: String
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

    /// `providerIDs` drawn from `source`, until a read of `manifests` moves
    /// them. Keeps nothing on disk without a `file`.
    init(
        source: VectorTileSource,
        providerIDs: Set<String>,
        since: Date = .distantPast,
        manifest: VectorTileArchiveManifest? = nil,
        written: Kept? = nil,
        language: String = VectorTileLabels.appLanguage,
        locale: Locale = .current,
        drawing: String = VectorTileDrawing.current,
        server: URL = VectorTileArchives.server,
        manifests: TileServerManifestReader? = nil,
        file: URL? = nil,
        mayAsk: @escaping @Sendable () -> Bool = { true },
        didMove: @escaping @Sendable () -> Void = { /* no-op default */ }
    ) {
        state = Mutex(State(source: source, manifest: manifest, since: since, locale: locale, written: written))
        self.providerIDs = providerIDs
        self.language = language
        self.drawing = drawing
        self.server = server
        self.manifests = manifests
        self.file = file
        self.mayAsk = mayAsk
        self.didMove = didMove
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
        locale: Locale = .current,
        drawing: String = VectorTileDrawing.current,
        server: URL = VectorTileArchives.server,
        mayAsk: @escaping @Sendable () -> Bool = { true },
        didMove: @escaping @Sendable () -> Void = { /* no-op default */ },
        launchedAt date: Date = Date()
    ) {
        let kept = file.flatMap(Kept.read(from:))
        guard let start = Self.start(
            bundled: bundled,
            kept: kept,
            server: server,
            language: language,
            at: date,
            unit: .reading(in: locale),
            drawing: drawing
        ) else { return nil }
        self.init(
            source: start.source,
            providerIDs: providerIDs,
            since: start.since,
            manifest: start.manifest,
            written: kept,
            language: language,
            locale: locale,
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
        unit: ReliefContours.Unit = .reading(in: .current),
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
                       kept.unit ?? unit == unit, kept.since <= date {
            kept.since
        } else {
            date
        }
        return Kept(
            manifest: manifest, source: source, since: since, language: language, drawing: drawing, unit: unit
        )
    }

    func source(for providerID: String) -> VectorTileSource? {
        providerIDs.contains(providerID) ? state.withLock { $0.source } : nil
    }

    /// Whom the tiles are drawn for now. Every drawing takes this from here as
    /// it starts, the downloaded countries' too, and not from the device, whose
    /// unit can change under a running app.
    var reader: VectorTileRasterizer.Reader {
        VectorTileRasterizer.Reader(language: language, locale: state.withLock { $0.locale })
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
    /// which does not wait for it. Where the unit of `locale` is another than
    /// the one drawn in, the map moves to it first.
    @discardableResult func refresh(in locale: Locale = .current) -> Task<Void, Never>? {
        let moved = state.withLock { state -> Bool in
            guard ReliefContours.Unit.reading(in: locale) != .reading(in: state.locale) else { return false }
            state.locale = locale
            state.since = Date()
            return true
        }
        if moved { didMove() }
        return read(unlessReadWithin: TileServerManifestReader.readInterval)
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
        let moved = state.withLock { state -> Bool in
            if let current = state.manifest, manifest.revision < current.revision { return false }
            let moved = state.source != source
            if moved {
                state.source = source
                // Read under the lock, so that no drawing that took the source
                // before this one began after it.
                state.since = Date()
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
                    manifest: manifest,
                    source: source,
                    since: state.since,
                    language: language,
                    drawing: drawing,
                    unit: .reading(in: state.locale)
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
            // What is not yet written goes first, whatever the read comes to: a
            // device offline makes none.
            keep()
            await manifests.read(unlessReadWithin: interval, mayAsk: mayAsk)
            if let served = manifests.served { adopt(served.map) }
        }
    }
}
