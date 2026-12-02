//
//  ReliefSquares.swift
//  OpenHikes
//
//  The heights a map tile's relief is drawn from (``ReliefHeights``), read
//  for the tile: which elevation squares its ground is in, those this device
//  already holds, one request for each of the rest, and the tile's own grid
//  sampled from them.
//
//  The squares are the ones a line with no heights is given
//  (``ElevationSquareLibrary``), read through the same library: what a
//  downloaded area brought first, then what the device keeps in `Caches`,
//  then the tile server. So a map shaded where the hiker downloaded a
//  country asks the network for nothing, and a square fetched to shade a
//  valley is there for the trail drawn in it.
//
//  ## Kept decoded, for the tiles beside this one
//
//  A screen of tiles shares a handful of squares, and each is drawn on a
//  thread of its own. So a square is held decoded for the next tile
//  (``keptSquares``, half a megabyte each), and a square already being
//  fetched for one tile is waited on by the others rather than fetched
//  again: twelve tiles of a valley ask for its two squares once.
//
//  ## An answer is whole, or says it is not
//
//  Every square a tile needs, or the tile is not the tile: one shaded on one
//  side of a square's edge and flat on the other would be filed for a week.
//  So where a square could not be had the answer is
//  ``Answer/unavailable(partial:)``, with the heights of the squares that
//  could: whoever asked draws the tile with the relief there is and does not
//  keep it (``VectorTileClient/Drawing/provisional(_:)``). That is what a
//  tile on the edge of a downloaded country is with no signal. The country's
//  heights reach a few kilometres past its outline, a wide tile's ground
//  reaches further, and the country's own side of the tile keeps its relief.
//
//  ## Never over a Low Data Mode connection
//
//  The tile cache refuses a constrained connection in its session as well
//  as in its policy, because a connection can become constrained after the
//  policy let the tile through. The squares a tile is shaded from are the
//  map's too, so they are asked for in a session that refuses one as well
//  (``sessionConfiguration``), and on the map's own short timeouts rather
//  than a line's: a tile somebody is looking at is waiting on them.
//
//  ## No suite reaches it
//
//  ``forThisLaunch()`` is `nil` under ``AppLaunchEnvironment/isRunningTests``,
//  as every set of squares' source is, with the one exception the map's own
//  tiles have: the launch the App Store frames are shot from
//  (``AppLaunchEnvironment/asksTileServer``), which draws the map a hiker
//  gets, relief and all. A suite hands this a library of its own.
//

import Foundation
import OrderedCollections
import os
import Synchronization

nonisolated final class ReliefSquares: Sendable {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Relief")

    /// Squares held decoded: what two screens of tiles at the widest shaded
    /// zoom are sampled from, some thirteen megabytes.
    static let keptSquares = 32

    /// How long one square's request may go quiet, and how long a tile's
    /// squares may take in all: the map's own tiles' patience
    /// (``VectorTileClient/requestTimeout``) and twice it, since a wide
    /// tile reads half a dozen.
    static let requestTimeout = VectorTileClient.requestTimeout
    static let resourceTimeout = VectorTileClient.requestTimeout * 2

    /// What became of a tile's heights.
    enum Answer: Sendable {
        /// The tile's ground, sampled.
        case heights(ReliefHeights)
        /// A tile too wide to be given relief: drawn without, and that is
        /// the tile.
        case unshaded
        /// Squares the tile needs could not be had. `partial` is the ground
        /// of those that could, with no height where the others are, or
        /// `nil` where none could: drawn with that much relief, and drawn
        /// again when the rest can be had.
        case unavailable(partial: ReliefHeights?)
    }

    private struct State {
        /// The squares held, the one used longest ago first. `nil` is sea.
        var kept: OrderedDictionary<ElevationSquare, ElevationSquareFile?> = [:]
        var fetching: [ElevationSquare: Task<ElevationSquareFile??, Never>] = [:]
    }

    private let library: ElevationSquareLibrary
    private let state = Mutex(State())

    init(library: ElevationSquareLibrary) {
        self.library = library
    }

    /// The app's, or `nil` in a suite, which reaches no tile server unless
    /// it is the App Store frames' (``AppLaunchEnvironment/asksTileServer``),
    /// as ``VectorTileArchives/forThisLaunch()`` is.
    ///
    /// A library of its own rather than ``ElevationSquareLibrary/live``, for
    /// the session (``sessionConfiguration``), over the folder that one
    /// keeps its squares in. So the tile server's list of archives is read
    /// by one more reader an hour, as each set's library reads it.
    static func forThisLaunch() -> ReliefSquares? {
        guard !AppLaunchEnvironment.isRunningTests || AppLaunchEnvironment.asksTileServer else { return nil }
        let server = SquareArchiveServer.live(
            .elevation,
            requestTimeout: requestTimeout,
            resourceTimeout: resourceTimeout,
            configuration: sessionConfiguration
        )
        let squares = ElevationSquareLibrary(database: server, downloads: OfflineCountryArchives.shared)
        return ReliefSquares(library: squares)
    }

    /// The session a tile's squares are asked for in: the squares' own, on
    /// the map's timeouts, and refusing a Low Data Mode connection, as the
    /// tile cache's session does. See this file's header.
    static var sessionConfiguration: URLSessionConfiguration {
        let configuration = SquareArchiveServer.sessionConfiguration(
            requestTimeout: requestTimeout,
            resourceTimeout: resourceTimeout
        )
        configuration.allowsConstrainedNetworkAccess = false
        return configuration
    }

    /// The heights under `tile`, fetching the squares this device does not
    /// hold. `@concurrent`, because decoding and sampling are milliseconds
    /// of work that must not land on whichever actor asked.
    @concurrent
    func heights(under tile: VectorTileAddress) async -> Answer {
        guard Self.shades(tile) else { return .unshaded }
        let squares = ReliefHeights.squares(under: tile)
        var read = held(squares)
        let fetches = state.withLock { state in
            squares.filter { read[$0] == nil }.map { square in (square, fetch(square, in: &state)) }
        }
        // Every fetch is waited on, the ones after a failure too: what they
        // bring is the relief the tile is drawn with meanwhile.
        for (square, fetch) in fetches {
            if let file = await fetch.value { read[square] = .some(file) }
        }
        return Self.answer(for: tile, from: read, of: squares)
    }

    /// The heights under `tile` from the squares this device holds alone,
    /// with ``Answer/unavailable(partial:)`` where one would have to be
    /// fetched. Reads the disk and asks nobody.
    func heldHeights(under tile: VectorTileAddress) -> Answer {
        guard Self.shades(tile) else { return .unshaded }
        let squares = ReliefHeights.squares(under: tile)
        return Self.answer(for: tile, from: held(squares), of: squares)
    }

    /// Whether this device holds every square `tile` is shaded from, so that
    /// ``heldHeights(under:)`` would be the tile's whole ground. Decodes the
    /// squares it finds and samples nothing.
    func holdsSquares(under tile: VectorTileAddress) -> Bool {
        let squares = ReliefHeights.squares(under: tile)
        return held(squares).count == squares.count
    }

    /// Whether `tile` is one this gives relief to at all.
    static func shades(_ tile: VectorTileAddress) -> Bool {
        tile.z >= ReliefHeights.minimumZoom
    }

    /// `tile`'s ground sampled from `read`: whole where it holds every one
    /// of `squares`, and otherwise what there is of it.
    private static func answer(
        for tile: VectorTileAddress,
        from read: [ElevationSquare: ElevationSquareFile?],
        of squares: [ElevationSquare]
    ) -> Answer {
        if read.count == squares.count, let whole = ReliefHeights(tile: tile, squares: read) {
            return .heights(whole)
        }
        guard !read.isEmpty else { return .unavailable(partial: nil) }
        return .unavailable(partial: ReliefHeights(tile: tile, squares: read, leavingMissingUnknown: true))
    }
}

// MARK: - Reading the squares

nonisolated private extension ReliefSquares {
    /// The squares of `squares` held here or by the library, each kept for
    /// the next tile.
    func held(_ squares: [ElevationSquare]) -> [ElevationSquare: ElevationSquareFile?] {
        var read: [ElevationSquare: ElevationSquareFile?] = [:]
        state.withLock { state in
            for square in squares {
                guard let kept = state.kept.removeValue(forKey: square) else { continue }
                // Used again: the last to go.
                state.kept[square] = kept
                read[square] = .some(kept)
            }
        }
        let missing = squares.filter { read[$0] == nil }
        guard !missing.isEmpty else { return read }
        let found = library.held(missing)
        guard !found.isEmpty else { return read }
        state.withLock { state in
            for (square, file) in found {
                keep(file, as: square, in: &state)
            }
        }
        return read.merging(found) { kept, _ in kept }
    }

    private func keep(_ file: ElevationSquareFile?, as square: ElevationSquare, in state: inout State) {
        state.kept.removeValue(forKey: square)
        state.kept[square] = file
        if state.kept.count > Self.keptSquares {
            state.kept.removeFirst(state.kept.count - Self.keptSquares)
        }
    }

    /// The fetch of `square` under way, or one started now: its file, `nil`
    /// inside for sea, `nil` outside where it could not be had.
    private func fetch(_ square: ElevationSquare, in state: inout State) -> Task<ElevationSquareFile??, Never> {
        if let running = state.fetching[square] { return running }
        let task = Task { [weak self] () -> ElevationSquareFile?? in
            guard let self else { return nil }
            let fetched = try? await library.files(of: [square])[square]
            self.state.withLock { state in
                state.fetching[square] = nil
                if let fetched { keep(fetched, as: square, in: &state) }
            }
            if fetched == nil {
                let name = ElevationSquareGrid.recordName(for: square)
                Self.logger.notice("Elevation square \(name, privacy: .public) could not be had: no relief yet.")
            }
            return fetched
        }
        state.fetching[square] = task
        return task
    }
}
