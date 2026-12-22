//
//  StubDownloadedSquares.swift
//  OpenHikesTests
//
//  The squares a suite's downloads hold, in place of
//  ``OfflineCountryArchives``: what every library of squares reads before
//  what it keeps and before the tile server.
//

import Foundation
@testable import OpenHikes
import Synchronization

/// Squares held as downloads, by name, which a case can change as an area
/// coming down, or one deleted, would.
///
/// `final class` behind a `Mutex` rather than an actor, for the reason
/// ``StubTrailCellDatabase`` gives: the libraries ask it synchronously.
nonisolated final class StubDownloadedSquares: DownloadedSquares {
    private struct State {
        var squares: [String: Data]
        var arrivals: [String: Date]
        var reads = 0
    }

    private let state: Mutex<State>

    /// - Parameter squares: What the downloads hold from the start, as if
    ///   they came down long before anything the case reads.
    init(_ squares: [String: Data] = [:]) {
        state = Mutex(State(squares: squares, arrivals: squares.mapValues { _ in .distantPast }))
    }

    /// The heights' squares, by where they are.
    convenience init(_ squares: [ElevationSquare: Data]) {
        self.init(Dictionary(uniqueKeysWithValues: squares.map { square, bytes in
            (ElevationSquareGrid.recordName(for: square), bytes)
        }))
    }

    /// How many squares were read out of the downloads.
    var reads: Int { state.withLock { $0.reads } }

    /// Holds `bytes` as the trail graph's region named `name`, from `arrival`
    /// on: an area that came down then.
    func install(_ bytes: Data, as name: String, at arrival: Date) {
        state.withLock { state in
            state.squares[name] = bytes
            state.arrivals[name] = arrival
        }
    }

    /// Changes what the downloads hold under `name`: a download landing, or
    /// one deleted when `bytes` is `nil`.
    func hold(_ bytes: Data?, as name: String) {
        state.withLock { state in
            state.squares[name] = bytes
            state.arrivals[name] = bytes.map { _ in .distantPast }
        }
    }

    func hold(_ bytes: Data?, as square: ElevationSquare) {
        hold(bytes, as: ElevationSquareGrid.recordName(for: square))
    }

    func squares(named names: [String], of set: SquareArchive) -> [String: Data] {
        state.withLock { state in
            let found = names.reduce(into: [:]) { found, name in found[name] = state.squares[name] }
            state.reads += found.count
            return found
        }
    }

    func trailGraphSquareArrival(named name: String) -> Date? {
        state.withLock { $0.arrivals[name] }
    }
}
