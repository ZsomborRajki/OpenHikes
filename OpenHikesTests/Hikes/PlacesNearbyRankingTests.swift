//
//  PlacesNearbyRankingTests.swift
//  OpenHikesTests
//
//  *Places Nearby*'s list is ranked once for the places and the origin it is
//  ranked from, and again only when one of them changes — not on every pass
//  of the screen's body (#1706). See ``HikePlacesNearbySession``. The order
//  itself is `PlacesNearbyTests`'.
//

import CoreLocation
import Foundation
import Observation
@testable import OpenHikes
import OpenHikesData
import Synchronization
import Testing

@MainActor
@Suite("Places Nearby ranking")
struct PlacesNearbyRankingTests {
    /// Ranks as the screen does, and counts how often it was asked to.
    private final class Tally {
        private(set) var rankings = 0

        func rank(
            _ held: [TrailPlaceRow],
            _ candidates: [TrailPlaceRow],
            _ origin: CLLocationCoordinate2D?
        ) -> [PlacesNearbyEntry] {
            rankings += 1
            return PlacesNearbyEntry.sorted(held: held, candidates: candidates, from: origin)
        }

        func ranking() -> PlacesNearbyRanking {
            PlacesNearbyRanking { [self] held, candidates, origin in rank(held, candidates, origin) }
        }
    }

    /// Raised from Observation's change callback, which may run anywhere.
    nonisolated private final class Flag: Sendable {
        private let raised = Mutex(false)

        var isRaised: Bool { raised.withLock { $0 } }

        func raise() {
            raised.withLock { $0 = true }
        }
    }

    private static let here = CLLocationCoordinate2D(latitude: 47.60, longitude: 12.90)
    private static let bench = TrailPlace(latitude: 47.603, longitude: 12.90, name: "Bench")
    private static let spring = TrailPlace(latitude: 47.601, longitude: 12.90, name: "Spring")
    private static let hut = TrailPlace(latitude: 47.609, longitude: 12.90, name: "Hut")

    /// Built afresh on every call, as a body builds them on every pass, so
    /// that the ranking cannot be answering on an array's identity alone.
    private static func rows(_ places: TrailPlace...) -> [TrailPlaceRow] {
        places.map { TrailPlaceRow(place: $0, anchor: nil) }
    }

    @Test("the same places from the same origin are ranked once")
    func samePlacesRankOnce() {
        let tally = Tally()
        var ranking = tally.ranking()

        let first = ranking.entries(
            held: Self.rows(Self.bench),
            candidates: Self.rows(Self.hut, Self.spring),
            from: Self.here
        )
        let second = ranking.entries(
            held: Self.rows(Self.bench),
            candidates: Self.rows(Self.hut, Self.spring),
            from: Self.here
        )

        #expect(tally.rankings == 1)
        #expect(second == first)
        #expect(second.map(\.entry.row.place.name) == ["Spring", "Bench", "Hut"])
    }

    @Test("a place found, renamed or moved, or another origin, is ranked again")
    func changesRankAgain() {
        let tally = Tally()
        var ranking = tally.ranking()
        let held = Self.rows(Self.bench)

        _ = ranking.entries(held: held, candidates: Self.rows(Self.hut), from: nil)
        _ = ranking.entries(held: held, candidates: Self.rows(Self.hut), from: Self.here)
        #expect(tally.rankings == 2, "the origin the first search gave")

        _ = ranking.entries(held: held, candidates: Self.rows(Self.hut, Self.spring), from: Self.here)
        #expect(tally.rankings == 3, "a place found")

        var renamed = Self.spring
        renamed.name = "Cold Spring"
        let named = ranking.entries(held: held, candidates: Self.rows(Self.hut, renamed), from: Self.here)
        #expect(tally.rankings == 4, "a place renamed")
        #expect(named.first?.entry.row.place.name == "Cold Spring", "and the row says so")

        var moved = Self.hut
        moved.latitude = 47.6005
        let nearer = ranking.entries(held: held, candidates: Self.rows(moved, renamed), from: Self.here)
        #expect(tally.rankings == 5, "a place moved")
        #expect(nearer.first?.entry.row.place.name == "Hut")

        _ = ranking.entries(held: held, candidates: Self.rows(moved, renamed), from: Self.bench.clCoordinate)
        #expect(tally.rankings == 6, "the hiker somewhere else")
    }

    /// The ranking is kept out of observation, so what has to redraw the
    /// screen when the origin moves is the read of the origin itself.
    @Test("the session's list is read with its origin, and follows it")
    func sessionFollowsItsOrigin() {
        let tally = Tally()
        let session = HikePlacesNearbySession(ranking: tally.ranking())
        let originMoved = Flag()

        let before = withObservationTracking {
            session.entries(held: Self.rows(Self.bench), candidates: Self.rows(Self.hut))
        } onChange: {
            originMoved.raise()
        }
        #expect(before.allSatisfy { $0.meters == nil })

        session.origin = Self.here
        // Observation calls back synchronously, inside the write.
        #expect(originMoved.isRaised, "the body that asked is drawn again")

        let after = session.entries(held: Self.rows(Self.bench), candidates: Self.rows(Self.hut))
        _ = session.entries(held: Self.rows(Self.bench), candidates: Self.rows(Self.hut))
        #expect(after.allSatisfy { $0.meters != nil })
        #expect(tally.rankings == 2)
    }
}
