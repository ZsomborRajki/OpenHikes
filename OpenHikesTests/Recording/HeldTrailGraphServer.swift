//
//  HeldTrailGraphServer.swift
//  OpenHikesTests
//
//  The trail graph's archive on the tile server, whole and with nothing in
//  it, whose answer for one region is held until the case lets it go: a
//  request still out as an area holding the region opens.
//
//  Its own file because two suites drive it: the trail maker's router over
//  downloaded ground, and the provider's dating of a region by its download.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

/// Every square absent from a whole-world archive, and the request for one
/// of them held on a gate, never a clock, so a loaded machine cannot answer
/// it first.
///
/// `final class` behind a `Mutex` rather than an actor, for the reason
/// ``StubTrailCellDatabase`` gives.
nonisolated final class HeldTrailGraphServer: TrailCellFetching, Sendable {
    private let name: String
    private let gate = TestGate()
    private let asked = Mutex(0)

    /// - Parameter name: The square whose request is held.
    init(holding name: String) {
        self.name = name
    }

    /// How many requests were made, held or not.
    var requests: Int { asked.withLock(\.self) }

    /// Returns once the request for the held square is out.
    func untilAsked(sourceLocation: SourceLocation = #_sourceLocation) async {
        await settleDelegateHop(until: "the held square to be asked for", sourceLocation: sourceLocation) {
            self.gate.isHolding
        }
    }

    /// Lets the held request answer, and every later one through.
    func answer() { gate.open() }

    @concurrent
    func fetch(cellsNamed names: [String]) async -> TrailCellFetch {
        asked.withLock { $0 += 1 }
        if names.contains(name) { await gate.wait() }
        return TrailCellFetch(
            manifest: .complete,
            cells: Dictionary(uniqueKeysWithValues: names.map { ($0, TrailCellFetch.Cell.absent) })
        )
    }
}
