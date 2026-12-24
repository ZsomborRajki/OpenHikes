//
//  TileServerManifest.swift
//  OpenHikes
//
//  The tile server's `manifest.json`, which names the archives the map is drawn
//  from (``VectorTileArchives``) and every set of squares is read from
//  (``SquareArchiveServer``), and the launch's one reader of it.
//

import Foundation
import os
import Synchronization

/// One document, of which the map's part has to be readable: where it is not,
/// nothing is taken from it, the squares' lists neither.
nonisolated struct TileServerManifest: Decodable, Equatable, Sendable {
    /// One archive of a set of squares.
    struct Archive: Codable, Equatable, Sendable {
        /// Its name on the server, without `.pmtiles`.
        var name: String
        /// ``SquareArchive/generation``'s, for the files it holds.
        var generation: Int
        /// The deepest zoom of its tiles.
        var zoom: Int

        /// Whether this build reads it as one of `set`'s.
        func isRead(as set: SquareArchive) -> Bool {
            generation == set.generation && zoom == set.zoom && set.isArchiveName(name)
        }
    }

    /// The document's version and revision, and the map's lists: the part the
    /// map keeps on disk.
    var map: VectorTileArchiveManifest
    /// Each set's archives, newest first. A set whose list this build cannot
    /// read, or that has none, is not in here.
    var squares: [SquareArchive: [Archive]]

    init(map: VectorTileArchiveManifest, squares: [SquareArchive: [Archive]]) {
        self.map = map
        self.squares = squares
    }

    init(from decoder: any Decoder) throws {
        map = try VectorTileArchiveManifest(from: decoder)
        squares = [:]
        let lists = try decoder.container(keyedBy: SquareArchive.self)
        for set in SquareArchive.allCases {
            // A set's list never keeps the map from its archives.
            squares[set] = try? lists.decode([Archive].self, forKey: set)
        }
    }

    /// The first of `set`'s archives that this build reads.
    func archive(of set: SquareArchive) -> String? {
        squares[set]?.first { $0.isRead(as: set) }?.name
    }

    /// The manifest this build was made with, or `nil` if it cannot be read,
    /// which `VectorTileArchiveManifestTests` holds against.
    static let bundled: Self? = {
        guard let url = Bundle.main.url(forResource: "VectorTileArchiveManifest", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }()
}

/// A set's list is under its ``SquareArchive/listName``.
nonisolated extension SquareArchive: CodingKey {}

/// Holds the newest manifest there is, the bundled one until the server's is
/// read, and how often that is: whoever asks, one read answers them all.
nonisolated final class TileServerManifestReader: Sendable {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TileServerManifest")

    /// How long a read is good for, one that failed too.
    static let readInterval: Duration = .seconds(3600)
    /// How long after a read a retired archive does not have it read again: a
    /// manifest that still names the archive is not mended by asking at once.
    static let retiredReadInterval: Duration = .seconds(60)

    /// The launch's. Asked for only behind a `…ForThisLaunch()`'s guard, so no
    /// suite reads through it. Its session refuses no connection: whoever has
    /// it read says whether the network may be asked.
    static let live = TileServerManifestReader(
        server: VectorTileArchives.server,
        bundled: .bundled,
        transport: SquareArchiveServer.liveTransport(SquareArchiveServer.sessionConfiguration(
            requestTimeout: VectorTileClient.requestTimeout,
            resourceTimeout: VectorTileClient.requestTimeout * 2
        ))
    )

    private struct State {
        var newest: TileServerManifest?
        /// Whether `newest` is the server's, and not the bundled one.
        var isServed = false
        /// When the last read ended.
        var lastRead: ContinuousClock.Instant?
        /// Whether the last read due could not be made, or failed.
        var lastReadFailed = false
        /// The read under way, which every other caller waits on.
        var reading: Task<Void, Never>?
    }

    let server: URL
    private let now: @Sendable () -> ContinuousClock.Instant
    private let transport: SquareArchiveServer.Transport
    private let state: Mutex<State>

    init(
        server: URL,
        bundled: TileServerManifest?,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        transport: @escaping SquareArchiveServer.Transport
    ) {
        self.server = server
        self.now = now
        self.transport = transport
        state = Mutex(State(newest: bundled))
    }

    var newest: TileServerManifest? { state.withLock { $0.newest } }

    /// ``newest`` where the server gave it in this launch. The map goes by this
    /// one: the manifest it has kept can be newer than the bundled one.
    var served: TileServerManifest? { state.withLock { $0.isServed ? $0.newest : nil } }

    var lastReadFailed: Bool { state.withLock { $0.lastReadFailed } }

    var readUnderWay: Task<Void, Never>? { state.withLock { $0.reading } }

    /// The read under way, or one started unless the last ended within
    /// `interval`. A task of its own, which no caller's cancellation reaches:
    /// ended with one, it would leave the manifest unread for a whole interval.
    ///
    /// - Parameter mayAsk: Whether the network may be asked for this caller. A
    ///   read it refuses is not made, and the next caller to come has it read.
    @discardableResult func startRead(unlessReadWithin interval: Duration, mayAsk: () -> Bool) -> Task<Void, Never>? {
        let instant = now()
        let isAllowed = mayAsk()
        return state.withLock { state in
            if let reading = state.reading { return reading }
            if let last = state.lastRead, instant - last < interval { return nil }
            guard isAllowed else {
                state.lastReadFailed = true
                return nil
            }
            let reading = Task { await self.fetch() }
            state.reading = reading
            return reading
        }
    }

    /// ``startRead(unlessReadWithin:mayAsk:)``, waited on until it has finished
    /// or the calling task is cancelled.
    func read(unlessReadWithin interval: Duration, mayAsk: () -> Bool) async {
        guard let reading = startRead(unlessReadWithin: interval, mayAsk: mayAsk) else { return }
        let (finished, finish) = AsyncStream.makeStream(of: Void.self)
        Task {
            await reading.value
            finish.finish()
        }
        for await _ in finished {
            // Nothing is ever sent: the loop ends when the stream does, or when
            // this task is cancelled.
        }
    }

    /// Keeps what the server answers, unless it is older than the one held or
    /// of a version this build does not read. A set it has no readable list for
    /// keeps the list held.
    @concurrent
    private func fetch() async {
        var request = URLRequest(
            url: server.appending(path: "manifest.json"),
            cachePolicy: .reloadRevalidatingCacheData,
            timeoutInterval: VectorTileClient.requestTimeout
        )
        request.setValue(TileCache.userAgent, forHTTPHeaderField: "User-Agent")
        var read: TileServerManifest?
        do {
            let (data, response) = try await transport(request)
            guard response.statusCode == Self.ok else {
                throw SquareArchiveServer.Failure.status(response.statusCode)
            }
            read = try JSONDecoder().decode(TileServerManifest.self, from: data)
        } catch {
            Self.logger.error(
                """
                The tile server's manifest was not read: \
                \(error.publicLogText, privacy: .public). \(error, privacy: .private)
                """
            )
        }
        let instant = now()
        state.withLock { state in
            state.reading = nil
            state.lastRead = instant
            state.lastReadFailed = read == nil
            guard var read, read.map.version == VectorTileArchiveManifest.currentVersion else { return }
            if let held = state.newest {
                guard read.map.revision >= held.map.revision else { return }
                read.squares.merge(held.squares) { list, _ in list }
            }
            state.newest = read
            state.isServed = true
        }
    }

    private static let ok = 200
}
