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

    /// How many squares were read out of the downloads.
    var reads: Int { state.withLock { $0.reads } }

    /// Changes what the downloads hold under `name`: a download landing, or
    /// one deleted when `bytes` is `nil`.
    func hold(_ bytes: Data?, as name: String) {
        state.withLock { state in
            state.squares[name] = bytes
            state.arrivals[name] = bytes.map { _ in .distantPast }
        }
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
