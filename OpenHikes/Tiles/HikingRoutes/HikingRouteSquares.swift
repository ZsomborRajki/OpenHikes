//
//  HikingRouteSquares.swift
//  OpenHikes
//
//  The hiking-routes layer's squares, as the map draws them: held in memory,
//  kept on disk, and fetched from the tile server by name for whatever
//  ground the map is about to draw (see ``SquareArchive``).
//
//  The renderer asks synchronously whether every square a tile needs is in
//  memory — see ``drawable(_:)`` — and that is all it ever waits on. Anything
//  else is ``request(_:for:whenDone:)``: the disk, then the network for the
//  rest, off the main thread and off MapKit's drawing threads, after which
//  the tile is drawn again. A tile that needs a square nobody can read stays
//  empty rather than being drawn without it, so a line never stops at the
//  edge of a square that failed.
//
//  **The disk never waits for the network.** A round reads what is kept,
//  tells the tiles that were waiting, and queues the rest for a request it
//  does not wait for, so a valley seen yesterday draws at once beside one
//  that is still on its way over one bar of signal.
//
//  **One request at a time.** Every tile's missing squares join one queue,
//  and a request takes up to ``squaresPerRequest`` of them once the one
//  before it has answered, so whatever queued meanwhile goes out together,
//  and the server asks for a request's squares a few at a time
//  (``SquareArchiveServer/concurrentRequests``). A pan over unseen ground
//  asks every few tiles, and a request for each would keep many open at
//  once, each for up to ``resourceTimeout``. The squares asked for most
//  recently go first, because they are the ground the map is on now.
//
//  **A request is a tile's, and is refused like one.** Whether the network
//  may be asked is ``TileNetworkPolicy``'s answer for a tile somebody is
//  looking at, asked again before every request, so Low Data Mode stops the
//  layer where it stops the map, even with a request out. A square that was
//  refused, or that failed, is left for a minute, and then the tiles that
//  asked for it meanwhile are drawn again — nothing else would ask, on a map
//  nobody is moving. Only those: a tile already drawn whole is not stroked
//  again every minute of an afternoon offline.
//
//  Like the day hikes' search, this draws only from squares that are the
//  whole world — every archive the tile server lists is — see
//  ``TrailCellFetch/Manifest``, because only then is a square with no tile a
//  square with no routes rather than one not built. Until the server lists
//  an archive of them this build reads, the layer draws nothing, and asks
//  again after ``unavailableRetry``.
//

import Algorithms
import Foundation
import MapKit
import OrderedCollections
import os
import Synchronization

/// Where the layer's squares come from.
nonisolated final class HikingRouteSquares: Sendable {
    private static let logger = Logger(subsystem: "OpenHikes", category: "HikingRoutes")

    /// How many points are held in memory, across every square: tens of
    /// megabytes, which is a region's every level several times over. Past it
    /// the squares drawn longest ago are let go. A point is 24 bytes, its map
    /// point and how far along its line it is (``DrawnRouteSquare/Line``), so
    /// this holds the 48 MB that three million bare map points did.
    static let maximumHeldPoints = 2_000_000
    /// How many squares are held, however few points they have: a sea of
    /// squares with no routes is still a square each.
    static let maximumHeldSquares = 400
    /// How many squares are kept on disk. A map view reads one to four of a
    /// level, so this is a few hundred views' worth.
    static let maximumStoredSquares = 600
    /// How many squares one request asks for.
    static let squaresPerRequest = 40
    /// How long a request may go quiet, and how long it may take in all, in
    /// seconds. Longer than the day hikes' search allows itself: nothing waits
    /// behind a failure here but the same request a minute later, and a
    /// region's few megabytes take most of a minute over one bar of signal.
    static let requestTimeout: TimeInterval = 30
    static let resourceTimeout: TimeInterval = 120
    /// How long a square that could not be read is left before it is asked
    /// for again, in seconds.
    static let failedRetry: TimeInterval = 60
    /// How long the layer waits before asking again whether there are squares
    /// at all, in seconds, after the server listed none this build reads.
    static let unavailableRetry: TimeInterval = 600

    /// The tile a redraw is owed to. One closure is kept for each, however
    /// often MapKit asks about a tile while its squares are on their way.
    nonisolated struct Tile: Hashable, Sendable {
        var x: Double
        var y: Double
        var zoomScale: Double
    }

    nonisolated private struct State {
        /// The squares in memory, the one drawn longest ago first.
        var held: OrderedDictionary<RouteSquare, DrawnRouteSquare> = [:]
        var heldPoints = 0
        var pending: Set<RouteSquare> = []
        /// Every square on its way: being read from the disk, queued for a
        /// request, or in one.
        var inFlight: Set<RouteSquare> = []
        /// The squares the disk did not have, waiting for a request, the
        /// one asked for most recently last.
        var queued: OrderedSet<RouteSquare> = []
        var failedUntil: [RouteSquare: Date] = [:]
        var unavailableUntil: Date?
        var waiting: [Tile: @Sendable () -> Void] = [:]
        /// The tiles refused while a square they need waits out a back-off,
        /// drawn again when the next one lapses.
        var afterBackOff: [Tile: @Sendable () -> Void] = [:]
        var isWorking = false
        /// Whether the one request there may be is out, or about to be.
        var isSending = false
        var isWakeScheduled = false

        /// `square` if it is held, now the one drawn most recently.
        @discardableResult mutating func use(_ square: RouteSquare) -> DrawnRouteSquare? {
            guard let drawn = held.removeValue(forKey: square) else { return nil }
            held[square] = drawn
            return drawn
        }

        /// When the soonest back-off after `moment` lapses, forgetting the
        /// ones that already have.
        mutating func soonestRetry(after moment: Date, now: Date) -> Date? {
            failedUntil = failedUntil.filter { $0.value > now }
            if let until = unavailableUntil, until <= now { unavailableUntil = nil }
            return (Array(failedUntil.values) + [unavailableUntil].compacted())
                .filter { $0 > moment }
                .min()
        }
    }

    private let state = Mutex(State())
    private let database: any TrailCellFetching
    private let store: TrailCellStore?
    private let clock: @Sendable () -> Date
    private let allowsFetching: @Sendable () -> Bool
    private let pause: @Sendable (TimeInterval) async -> Void

    /// - Parameters:
    ///   - directory: Where fetched squares are kept between launches; a
    ///     suite passes one of its own, and must. See *Deliberate test seams*
    ///     in the repository instructions.
    ///   - clock: Now. It is read with the squares' state locked too, on
    ///     the terms `allowsFetching` is.
    ///   - allowsFetching: Whether the network may be asked at all, just
    ///     before it is: before each request, with the squares' state
    ///     locked, so the answer and the queue it judges are one moment's.
    ///     It must answer at once and never call back into the squares,
    ///     whose lock is not reentrant.
    ///   - pause: Waits out a back-off before the renderers draw again.
    init(
        database: any TrailCellFetching,
        directory: URL? = HikingRouteSquares.defaultDirectory(),
        clock: @escaping @Sendable () -> Date = { Date() },
        allowsFetching: @escaping @Sendable () -> Bool = { true },
        pause: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    ) {
        self.database = database
        self.clock = clock
        self.allowsFetching = allowsFetching
        self.pause = pause
        store = directory.map { directory in
            TrailCellStore(directory: directory, maximumFiles: Self.maximumStoredSquares, clock: clock)
        }
    }

    /// The squares for this launch, read from the tile server, or `nil` for a
    /// launch under test, UI tests included: no suite reaches the tile server
    /// (see ``SquareArchiveServer``), unless it is the App Store frame the
    /// layer is shown in (``AppLaunchEnvironment/asksHikingRoutes``).
    static func forThisLaunch() -> HikingRouteSquares? {
        guard !AppLaunchEnvironment.isRunningTests || AppLaunchEnvironment.asksHikingRoutes else { return nil }
        // A square is asked for because the map is drawing its ground, so it
        // is refused where a tile somebody is looking at would be.
        let tilesMayBeFetched: @Sendable () -> Bool = {
            TileNetworkPolicy.decide(.interactive, conditions: TileCache.shared.networkConditions).isAllowed
        }
        return HikingRouteSquares(database: liveDatabase(), allowsFetching: tilesMayBeFetched)
    }

    /// The tile server, as the layer reads it: its own archive, never the
    /// day hikes', on its own timeouts.
    static func liveDatabase() -> SquareArchiveServer {
        SquareArchiveServer.live(.routes, requestTimeout: requestTimeout, resourceTimeout: resourceTimeout)
    }

    /// `Caches`, beside the day hikes' squares: everything here is
    /// OpenStreetMap's and comes back with the next fetch.
    static func defaultDirectory() -> URL? {
        FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("HikingRouteSquares", isDirectory: true)
    }
}

// MARK: - What the renderer asks

nonisolated extension HikingRouteSquares {
    /// Whether every one of `squares` is in memory. Asking counts as using
    /// them: a tile that may be drawn is about to be.
    func holdsAll(_ squares: [RouteSquare]) -> Bool {
        state.withLock { state in
            guard squares.allSatisfy({ state.held[$0] != nil }) else { return false }
            for square in squares {
                state.use(square)
            }
            return true
        }
    }

    /// Every one of `squares` when all of them are in memory, and none when
    /// any is not: a tile is drawn whole or not at all.
    func drawable(_ squares: [RouteSquare]) -> [DrawnRouteSquare] {
        state.withLock { state in
            guard squares.allSatisfy({ state.held[$0] != nil }) else { return [] }
            return squares.compactMap { state.use($0) }
        }
    }

    /// Brings `squares` into memory — from disk, or from the database — and
    /// calls `whenDone` once any of them is, or once they cannot be; a tile
    /// still short of a square asks again and is kept waiting. Nothing is
    /// asked about a square that failed a moment ago, or while the layer
    /// knows there are no squares to read; `whenDone` is kept then until the
    /// back-off lapses.
    ///
    /// - Returns: whether `whenDone` will be called — every time but when
    ///   all of `squares` are in memory already.
    @discardableResult func request(
        _ squares: [RouteSquare],
        for tile: Tile,
        whenDone: @escaping @Sendable () -> Void
    ) -> Bool {
        let now = clock()
        let (kept, starts) = state.withLock { state -> (Bool, Bool) in
            if let until = state.unavailableUntil, until > now {
                state.afterBackOff[tile] = whenDone
                return (true, false)
            }
            let wanted = squares.filter { square in
                state.held[square] == nil
                    && !state.inFlight.contains(square)
                    && (state.failedUntil[square].map { $0 <= now } ?? true)
            }
            let waitsOnSomething = squares.contains { state.inFlight.contains($0) || state.pending.contains($0) }
            guard !wanted.isEmpty || waitsOnSomething else {
                guard squares.contains(where: { state.held[$0] == nil }) else { return (false, false) }
                state.afterBackOff[tile] = whenDone
                return (true, false)
            }
            state.pending.formUnion(wanted)
            state.waiting[tile] = whenDone
            guard !state.isWorking else { return (true, false) }
            state.isWorking = true
            return (true, true)
        }
        if starts {
            Task { await self.work() }
        }
        return kept
    }

}

// MARK: - Bringing squares in

nonisolated private extension HikingRouteSquares {
    /// What ``sendQueued()`` does next with what is queued.
    enum Turn {
        /// Asks the database for these, in one request.
        case send([RouteSquare])
        /// Lets these go unsent, because the network may not be asked.
        case refuse([RouteSquare])
        /// Lets these go unsent, because the squares are not the whole
        /// world and the layer draws nothing until it asks again.
        case skip([RouteSquare])

        var squares: [RouteSquare] {
            switch self {
            case .send(let squares), .refuse(let squares), .skip(let squares): squares
            }
        }
    }

    /// Takes what is pending until nothing is: the disk at once, and the
    /// rest queued for a request this does not wait for.
    @concurrent
    func work() async {
        while true {
            let batch = state.withLock { state -> [RouteSquare] in
                let batch = Array(state.pending)
                state.pending = []
                state.inFlight.formUnion(batch)
                if batch.isEmpty { state.isWorking = false }
                return batch
            }
            guard !batch.isEmpty else { return }
            let fromDisk = batch.compactMap { square in
                readStored(square).map { (square, $0) }
            }
            hold(fromDisk)
            let stored = Set(fromDisk.map(\.0))
            if !stored.isEmpty { finish(stored) }
            let missing = batch.filter { !stored.contains($0) }
            if !missing.isEmpty { queue(missing) }
        }
    }

    /// Queues `missing` for a request, and starts sending when nothing is
    /// being sent.
    func queue(_ missing: [RouteSquare]) {
        let starts = state.withLock { state -> Bool in
            state.queued.append(contentsOf: missing)
            guard !state.isSending else { return false }
            state.isSending = true
            return true
        }
        if starts {
            Task { await self.sendQueued() }
        }
    }

    /// Sends what is queued, a request's worth at a time and one request at
    /// a time, until nothing is.
    ///
    /// Whether the network may be asked is asked again before each request,
    /// because each can be a minute over one bar of signal, long enough for
    /// Low Data Mode to be turned on. When it may not be, or the layer has
    /// since learned there are no squares to read, nothing queued is sent:
    /// it is let go as a refused square is, and its tiles wait out the
    /// back-off. What earlier requests brought in is kept.
    @concurrent
    func sendQueued() async {
        while let turn = nextTurn() {
            switch turn {
            case .send(let squares):
                await fetch(squares)
            case .refuse(let squares):
                Self.logger.notice("Hiking route squares are not fetched on this connection.")
                fail(squares)
            case .skip:
                break
            }
            finish(Set(turn.squares))
            // After they are let go, so nothing the wake is for is still on
            // its way.
            scheduleWake()
        }
    }

    /// What ``sendQueued()`` does next, or `nil` when nothing is queued —
    /// and then it has stopped.
    func nextTurn() -> Turn? {
        state.withLock { state in
            guard !state.queued.isEmpty else {
                state.isSending = false
                return nil
            }
            // Both asked with the queue in hand rather than before it, so a
            // square queued meanwhile — by a tile asking again once a
            // back-off lapsed — is not judged by an answer from inside it.
            guard allowsFetching() else {
                defer { state.queued = [] }
                return .refuse(Array(state.queued))
            }
            if let until = state.unavailableUntil, until > clock() {
                defer { state.queued = [] }
                return .skip(Array(state.queued))
            }
            // The squares asked for most recently first: the ground the map
            // is on now.
            let squares = Array(state.queued.suffix(Self.squaresPerRequest))
            state.queued.removeLast(squares.count)
            return .send(squares)
        }
    }

    /// Lets go of `squares` and tells every waiting tile to ask again.
    func finish(_ squares: Set<RouteSquare>) {
        let waiting = state.withLock { state in
            state.inFlight.subtract(squares)
            defer { state.waiting = [:] }
            return Array(state.waiting.values)
        }
        for whenDone in waiting {
            whenDone()
        }
    }

    func readStored(_ square: RouteSquare) -> DrawnRouteSquare? {
        guard let bytes = store?.bytes(ofCellNamed: RouteSquareGrid.recordName(for: square)),
              let file = try? RouteSquareFile(decoding: bytes)
        else { return nil }
        return DrawnRouteSquare(file, square: square)
    }

    /// One request for `squares`, read into memory and kept on disk.
    func fetch(_ squares: [RouteSquare]) async {
        let names = squares.map(RouteSquareGrid.recordName(for:))
        let started = ContinuousClock.now
        let answer: TrailCellFetch
        do {
            answer = try await database.fetch(cellsNamed: names)
        } catch {
            Self.logger.error(
                "Hiking route squares could not be reached: \(error.localizedDescription, privacy: .public)"
            )
            fail(squares)
            return
        }
        switch answer.manifest {
        case .complete:
            break
        case .absent, .partial:
            Self.logger.notice("The hiking route squares are not the whole world, so the layer draws nothing.")
            state.withLock { $0.unavailableUntil = clock().addingTimeInterval(Self.unavailableRetry) }
            return
        case .unread:
            Self.logger.error("The hiking route squares' manifest could not be read, so the squares wait a minute.")
            fail(squares)
            return
        }
        var read: [(RouteSquare, DrawnRouteSquare)] = []
        var kept: [(name: String, bytes: Data)] = []
        var failed: [RouteSquare] = []
        for (square, name) in zip(squares, names) {
            switch answer.cells[name] ?? .failed {
            case .found(let bytes):
                guard let file = try? RouteSquareFile(decoding: bytes) else {
                    Self.logger.error("Hiking route square \(name, privacy: .public) is not a file this build reads.")
                    failed.append(square)
                    continue
                }
                read.append((square, DrawnRouteSquare(file, square: square)))
                kept.append((name: name, bytes: bytes))
            case .absent:
                // No record in a set that is the whole world: no routes here,
                // and worth remembering as such.
                read.append((square, .empty))
                kept.append((name: name, bytes: RouteSquareFile(routes: [], lines: [], coordinateScale: 1).encoded()))
            case .failed:
                failed.append(square)
            }
        }
        store?.save(kept)
        hold(read)
        fail(failed)
        // Counts only: which squares were read is where the hiker is looking.
        Self.logger.notice(
            """
            Fetched \(read.count, privacy: .public) hiking route squares, \
            \(kept.reduce(0) { $0 + $1.bytes.count }, privacy: .public) bytes, \
            \(failed.count, privacy: .public) failed, in \(started.duration(to: .now), privacy: .public).
            """
        )
    }

    func hold(_ squares: [(RouteSquare, DrawnRouteSquare)]) {
        guard !squares.isEmpty else { return }
        state.withLock { state in
            for (square, drawn) in squares where state.held[square] == nil {
                state.held[square] = drawn
                state.heldPoints += drawn.pointCount
            }
            while state.heldPoints > Self.maximumHeldPoints || state.held.count > Self.maximumHeldSquares,
                  state.held.count > 1 {
                state.heldPoints -= state.held.removeFirst().value.pointCount
            }
        }
    }

    /// Leaves `squares` alone for ``failedRetry``. The wake that ends the
    /// back-off is set by ``sendQueued()``, once they are let go.
    func fail(_ squares: [RouteSquare]) {
        guard !squares.isEmpty else { return }
        let until = clock().addingTimeInterval(Self.failedRetry)
        state.withLock { state in
            for square in squares {
                state.failedUntil[square] = until
            }
        }
    }

    /// Draws again, when the soonest back-off lapses, every tile refused
    /// while it lasted: one wake at a time, however many squares are waiting
    /// one out. A tile still short of a square in a later back-off is
    /// refused again, and waits for that one.
    ///
    /// - Parameter last: The back-off the wake before this one waited out.
    ///   Only a later one is waited for, so a clock that stands still — a
    ///   suite's — cannot have this wake itself for ever.
    func scheduleWake(after last: Date? = nil) {
        let now = clock()
        let due = state.withLock { state -> Date? in
            guard !state.isWakeScheduled,
                  let due = state.soonestRetry(after: max(now, last ?? now), now: now)
            else { return nil }
            state.isWakeScheduled = true
            return due
        }
        guard let due else { return }
        Task {
            await pause(due.timeIntervalSince(now))
            let refused = state.withLock { state in
                state.isWakeScheduled = false
                defer { state.afterBackOff = [:] }
                return Array(state.afterBackOff.values)
            }
            for whenDone in refused {
                whenDone()
            }
            // A square that failed after this wake was set is still waiting.
            scheduleWake(after: due)
        }
    }
}
