//
//  StubDownloadedRegions.swift
//  OpenHikesTests
//
//  The trail graph's regions a suite's downloads hold, in place of
//  ``OfflineCountryArchives``: what the library and the provider read before
//  the tile server, and when each came onto the device.
//
//  Its own file because two suites drive it: the library's, and the
//  provider's with downloads.
//

import Foundation
@testable import OpenHikes
import Synchronization

/// Regions held as downloads, by name, which a case can add to as an area
/// coming down would.
///
/// `final class` behind a `Mutex` rather than an actor, for the reason
/// ``StubTrailCellDatabase`` gives: the library asks it synchronously.
nonisolated final class StubDownloadedRegions: DownloadedTrailGraphSquares, Sendable {
    private struct State {
        var regions: [String: Data]
        var arrivals: [String: Date]
        var reads = 0
    }

    private let state: Mutex<State>

    /// - Parameter regions: What the downloads hold from the start, as if
    ///   they came down long before anything the case reads.
    init(_ regions: [String: Data] = [:]) {
        state = Mutex(State(regions: regions, arrivals: regions.mapValues { _ in .distantPast }))
    }

    /// How many regions were read out of the downloads.
    var reads: Int { state.withLock { $0.reads } }

    /// Holds `bytes` as the region named `name`, from `arrival` on: an area
    /// that came down then.
    func install(_ bytes: Data, as name: String, at arrival: Date) {
        state.withLock { state in
            state.regions[name] = bytes
            state.arrivals[name] = arrival
        }
    }

    func trailGraphSquare(named name: String) -> Data? {
        state.withLock { state in
            guard let bytes = state.regions[name] else { return nil }
            state.reads += 1
            return bytes
        }
    }

    func trailGraphSquareArrival(named name: String) -> Date? {
        state.withLock { $0.arrivals[name] }
    }
}
