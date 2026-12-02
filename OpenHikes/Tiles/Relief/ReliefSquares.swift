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
//  ## An answer is whole
//
//  Every square a tile needs, or no heights: a tile shaded on one side of a
//  square's edge and flat on the other would be filed as the tile. Whoever
//  asked draws the tile without its relief and does not keep it
//  (``VectorTileClient/Drawing/provisional(_:)``).
//
//  ## No suite reaches it
//
//  ``forThisLaunch()`` is `nil` under ``AppLaunchEnvironment/isRunningTests``,
//  as every set of squares' source is. A suite hands this a library of its
//  own.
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

    /// What became of a tile's heights.
    enum Answer: Sendable {
        /// The tile's ground, sampled.
        case heights(ReliefHeights)
        /// A tile too wide to be given relief: drawn without, and that is
        /// the tile.
        case unshaded
        /// Squares the tile needs could not be had: drawn without, and
        /// drawn again when they can.
        case unavailable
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

    /// The app's, or `nil` in a suite, which reaches no tile server.
    static func forThisLaunch() -> ReliefSquares? {
        guard !AppLaunchEnvironment.isRunningTests || AppLaunchEnvironment.asksTileServer else { return nil }
        return ReliefSquares(library: .live)
    }

    /// The heights under `tile`, fetching the squares this device does not
    /// hold. `@concurrent`, because decoding and sampling are milliseconds
    /// of work that must not land on whichever actor asked.
    @concurrent
    func heights(under tile: VectorTileAddress) async -> Answer {
        guard tile.z >= ReliefHeights.minimumZoom else { return .unshaded }
        let squares = ReliefHeights.squares(under: tile)
        var read = held(squares)
        let fetches = state.withLock { state in
            squares.filter { read[$0] == nil }.map { square in (square, fetch(square, in: &state)) }
        }
        for (square, fetch) in fetches {
            guard let file = await fetch.value else { return .unavailable }
            read[square] = .some(file)
        }
        return ReliefHeights(tile: tile, squares: read).map(Answer.heights) ?? .unavailable
    }

    /// The heights under `tile` from the squares this device holds alone:
    /// `nil` where one would have to be fetched, or the tile is too wide to
    /// be given relief. Reads the disk and asks nobody.
    func heldHeights(under tile: VectorTileAddress) -> ReliefHeights? {
        guard tile.z >= ReliefHeights.minimumZoom else { return nil }
        return ReliefHeights(tile: tile, squares: held(ReliefHeights.squares(under: tile)))
    }

    /// Whether `tile` is one this gives relief to at all.
    static func shades(_ tile: VectorTileAddress) -> Bool {
        tile.z >= ReliefHeights.minimumZoom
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
