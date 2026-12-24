//
//  ReliefSquares.swift
//  OpenHikes
//
//  The heights a map tile's relief is drawn from (``ReliefHeights``), out of
//  the elevation squares: what this device holds, one request for each of the
//  rest, and the tile's own grid sampled from them. Read through the library a
//  line with no heights is given them by (``ElevationSquareLibrary``):
//  downloads, `Caches`, then the tile server.
//

import Foundation
import OrderedCollections
import os
import Synchronization

nonisolated final class ReliefSquares: Sendable {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Relief")

    /// Squares held decoded for the tiles beside this one: what two screens of
    /// tiles at the widest shaded zoom are sampled from, some thirteen
    /// megabytes.
    static let keptSquares = 32

    /// How long one square's request may go quiet, and a tile's squares may
    /// take in all: the patience of the map's own tiles, which wait on them,
    /// and twice it, since a wide tile reads half a dozen.
    static let requestTimeout = VectorTileClient.requestTimeout
    static let resourceTimeout = VectorTileClient.requestTimeout * 2

    /// What became of a tile's heights. An answer is whole or says it is not: a
    /// tile shaded on one side of a square's edge alone would be filed for a
    /// week (``VectorTileClient/Drawing/provisional(_:)``).
    enum Answer: Sendable {
        case heights(ReliefHeights)
        /// A tile too wide to be given relief: drawn without, and kept.
        case unshaded
        /// Squares the tile needs could not be had, as at the edge of a
        /// downloaded country with no signal. `partial` is the ground of those
        /// that could, or `nil` where none could.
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

    /// The app's, or `nil` in a suite, which reaches no tile server unless it
    /// is the App Store frames'
    /// (``AppLaunchEnvironment/Configuration/asksTileServer``).
    ///
    /// A library of its own rather than ``ElevationSquareLibrary/live``, for
    /// ``sessionConfiguration``, over the same folder.
    static func forThisLaunch() -> ReliefSquares? {
        guard !AppLaunchEnvironment.isRunningTests || AppLaunchEnvironment.launch.asksTileServer else { return nil }
        let server = SquareArchiveServer.live(
            .elevation,
            requestTimeout: requestTimeout,
            resourceTimeout: resourceTimeout,
            configuration: sessionConfiguration,
            mayReadManifest: VectorTileArchives.mayAsk
        )
        let squares = ElevationSquareLibrary(server: server, downloads: OfflineCountryArchives.shared)
        return ReliefSquares(library: squares)
    }

    /// The squares' own session, on the map's timeouts, and refusing a Low Data
    /// Mode connection as the tile cache's does: a connection can become
    /// constrained after the policy let the tile through.
    static var sessionConfiguration: URLSessionConfiguration {
        let configuration = SquareArchiveServer.sessionConfiguration(
            requestTimeout: requestTimeout,
            resourceTimeout: resourceTimeout
        )
        configuration.allowsConstrainedNetworkAccess = false
        return configuration
    }

    /// The heights under `tile`, fetching the squares this device does not
    /// hold. Decoding and sampling are milliseconds of work.
    @concurrent
    func heights(under tile: VectorTileAddress) async -> Answer {
        guard Self.shades(tile) else { return .unshaded }
        let squares = ReliefHeights.squares(under: tile)
        var read = held(squares)
        let fetches = state.withLock { state in
            squares.filter { read[$0] == nil }.map { square in (square, fetch(square, in: &state)) }
        }
        // Every fetch is waited on, the ones after a failure too: the tile is
        // drawn with what they bring.
        for (square, fetch) in fetches {
            if let file = await fetch.value { read[square] = .some(file) }
        }
        return Self.answer(for: tile, from: read, of: squares)
    }

    /// The heights under `tile` from the squares this device holds alone. Reads
    /// the disk and asks nobody.
    func heldHeights(under tile: VectorTileAddress) -> Answer {
        guard Self.shades(tile) else { return .unshaded }
        let squares = ReliefHeights.squares(under: tile)
        return Self.answer(for: tile, from: held(squares), of: squares)
    }

    /// Whether this device holds every square `tile` is shaded from. Decodes
    /// the squares it finds and samples nothing.
    func holdsSquares(under tile: VectorTileAddress) -> Bool {
        let squares = ReliefHeights.squares(under: tile)
        return held(squares).count == squares.count
    }

    static func shades(_ tile: VectorTileAddress) -> Bool {
        tile.z >= ReliefHeights.minimumZoom
    }

    /// `tile`'s ground sampled from `read`, which holds no square that is not
    /// one of `squares`, so the counts say whether it is whole.
    private static func answer(
        for tile: VectorTileAddress,
        from read: [ElevationSquare: ElevationSquareFile?],
        of squares: [ElevationSquare]
    ) -> Answer {
        guard !read.isEmpty else { return .unavailable(partial: nil) }
        let heights = ReliefHeights(tile: tile, squares: read)
        return read.count == squares.count ? .heights(heights) : .unavailable(partial: heights)
    }
}

// MARK: - Reading the squares

nonisolated private extension ReliefSquares {
    /// Those of `squares` held here or by the library, each kept for the next
    /// tile.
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
                Self.logger.notice("Elevation square \(name, privacy: .private) could not be had: no relief yet.")
            }
            return fetched
        }
        state.fetching[square] = task
        return task
    }
}
