//
//  HikePlacesAroundAskingTests.swift
//  OpenHikesTests
//
//  When *Places Around Trail* and *Places Nearby* are searching, and when they
//  are not.
//
//  The promise under test is that a search is under way only while a request
//  is out: one that was never made, or was cut off, must not read as one the
//  hiker has only to wait for. And that whatever kept a search from being made
//  leaves it owed, so it goes out once that is gone.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Synchronization
import Testing

@MainActor
@Suite("Asking for places around a trail")
struct HikePlacesAroundAskingTests {
    /// Answers every search with one spring, and remembers what was asked.
    private final class SpringSource: TrailPointSourcing, Sendable {
        private let asked = Mutex<[Set<TrailPlaceSymbol>]>([])

        var kinds: [Set<TrailPlaceSymbol>] { asked.withLock { $0 } }

        func places(near _: CommunitySearchArea, showing symbols: Set<TrailPlaceSymbol>) -> [TrailPlace] {
            asked.withLock { $0.append(symbols) }
            return [HikePlacesAroundAskingTests.spring]
        }
    }

    /// Gives up on every search, as one whose own request was cancelled does.
    private struct CancellingSource: TrailPointSourcing {
        func places(near _: CommunitySearchArea, showing _: Set<TrailPlaceSymbol>) throws -> [TrailPlace] {
            throw CancellationError()
        }
    }

    private static let route = [
        RouteCoordinate(latitude: 47.60, longitude: 12.98),
        RouteCoordinate(latitude: 47.62, longitude: 12.98),
    ]
    nonisolated private static let spring = TrailPlace(
        latitude: 47.61,
        longitude: 12.98,
        symbol: .water,
        osm: TrailPlaceOSM(elementType: "node", elementID: 1)
    )
    private static let area = CommunitySearchArea(
        coordinate: CLLocationCoordinate2D(latitude: 47.61, longitude: 12.98),
        radiusMeters: 1500
    )

    // MARK: - Places Around Trail

    @Test("a search is not under way until it is asked, and is from then to its answer")
    func searchingOnlyWhileARequestIsOut() async {
        let search = HikePlacesAroundSearch()
        #expect(search.phase == .idle)

        let out = search.search(along: Self.route, from: SpringSource(), showing: [.water])
        #expect(search.phase == .searching)
        await out.value
        #expect(search.phase == .found)
    }

    @Test("with no kind, no source or no line nothing is asked, and the search stays owed")
    func nothingToAskLeavesTheSearchOwed() async {
        let search = HikePlacesAroundSearch()
        let source = SpringSource()

        #expect(search.ask(along: Self.route, from: source, showing: []) == nil)
        #expect(search.ask(along: Self.route, from: nil, showing: [.water]) == nil)
        #expect(search.ask(along: [], from: source, showing: [.water]) == nil, "a line not read yet, or none")
        #expect(search.phase == .idle)
        #expect(search.needsSearch(showing: [.water]))

        await search.ask(along: Self.route, from: source, showing: [.water])?.value
        #expect(search.phase == .found)
        #expect(source.kinds == [[.water]])
    }

    @Test("a search cut off before it found anything is not under way, and is asked again")
    func cancelledSearchIsNotUnderWay() async {
        let search = HikePlacesAroundSearch()
        let out = search.search(along: Self.route, from: SpringSource(), showing: [.water])

        search.end()
        #expect(search.phase == .idle)
        #expect(search.needsSearch(showing: [.water]))
        await out.value
        #expect(search.phase == .idle)
    }

    @Test("a search its source gave up on ends, keeping what was found before it")
    func searchTheSourceGaveUpOnEnds() async {
        let search = HikePlacesAroundSearch()
        await search.search(along: Self.route, from: CancellingSource(), showing: [.water]).value
        #expect(search.phase == .idle)
        #expect(search.needsSearch(showing: [.water]))

        await search.search(along: Self.route, from: SpringSource(), showing: [.water]).value
        await search.search(along: Self.route, from: CancellingSource(), showing: [.water, .summit]).value
        #expect(search.phase == .found)
        #expect(search.needsSearch(showing: [.water, .summit]))
    }

    /// The request goes on when the last kind goes off, so a kind it asked
    /// for is waited for when it comes back, and one it left out is asked for
    /// in its place.
    @Test("a kind back on after the last went off mid-search is found, asked for or not")
    func kindBackOnMidSearchIsFound() async {
        let source = SpringSource()
        let search = HikePlacesAroundSearch()
        let out = search.search(along: Self.route, from: source, showing: [.water])

        #expect(search.ask(along: Self.route, from: source, showing: []) == nil, "the last kind goes off")
        #expect(!search.needsSearch(showing: [.water]), "back on, it is what the request out asks for")
        #expect(search.needsSearch(showing: [.shelter]), "and another kind is not")

        let replacing = search.ask(along: Self.route, from: source, showing: [.shelter])
        #expect(search.phase == .searching)
        await out.value
        await replacing?.value
        #expect(search.phase == .found)
        #expect(source.kinds.last == [.shelter])
    }

    // MARK: - Every kind off

    @Test("a finder waits for a kind only when it could search and every kind is off")
    func waitsForAKind() {
        let filter = TrailPlaceFilter(defaults: nil)
        let finder = TrailPointFinder(source: SpringSource(), filter: filter)
        let sourceless = TrailPointFinder(filter: filter)
        #expect(!finder.needsKind)

        for kind in TrailPointQuery.searchableSymbols { filter.setShows(false, kind) }
        #expect(finder.needsKind)
        #expect(!sourceless.needsKind, "no kind would make it search")

        filter.setShows(true, .water)
        #expect(!finder.needsKind)
    }

    // MARK: - Places Nearby

    @Test("a first search refused for want of a kind is asked once one is on")
    func nearbyAsksOnceAKindIsOn() {
        var asked = PlacesNearbySearch()
        asked.ask(Self.area, for: [], isTaken: false)

        #expect(asked.owed(showing: [], isSearching: false) == nil)
        #expect(asked.owed(showing: [.water], isSearching: false) == Self.area)
    }

    /// Leaving the screen cancels what is out. Come back to with every kind
    /// off, it cannot be asked again there and then.
    @Test("a search cut off is asked again by the kind it had asked for, once that is back on")
    func nearbyAsksAgainWhatWasCutOff() {
        var asked = PlacesNearbySearch()
        asked.ask(Self.area, for: [.water], isTaken: true)
        #expect(asked.owed(showing: [.water], isSearching: true) == nil, "still out, so waited for")

        asked.ask(Self.area, for: [], isTaken: false)
        #expect(asked.owed(showing: [.water], isSearching: false) == Self.area)

        asked.ask(Self.area, for: [.water], isTaken: true)
        asked.answer(keeping: [.water])
        #expect(asked.owed(showing: [.water], isSearching: false) == nil, "answered")
    }

    @Test("a kind off as the answer lands and back on later is asked for")
    func nearbyAsksForAKindDroppedAtLanding() {
        var asked = PlacesNearbySearch()
        asked.ask(Self.area, for: [.water], isTaken: true)
        asked.answer(keeping: [])

        #expect(asked.owed(showing: [], isSearching: false) == nil)
        #expect(asked.owed(showing: [.water], isSearching: false) == Self.area)
    }

    @Test("an area with more than was handed over is asked again once nothing of it is on the list")
    func nearbyAsksForWhatWasCutAway() {
        var asked = PlacesNearbySearch()
        asked.ask(Self.area, for: [.parking, .shelter], isTaken: true)
        asked.answer(keeping: [.parking, .shelter], isCut: true)

        #expect(asked.owed(showing: [.shelter], isSearching: false, listsNothing: false) == nil, "a filter")
        #expect(asked.owed(showing: [.shelter], isSearching: true, listsNothing: true) == nil, "already asking")
        #expect(asked.owed(showing: [.shelter], isSearching: false, listsNothing: true) == Self.area)

        asked.ask(Self.area, for: [.shelter], isTaken: true)
        asked.answer(keeping: [.shelter], isCut: true)
        #expect(asked.owed(showing: [.shelter], isSearching: false, listsNothing: true) == nil, "never twice")

        asked.ask(Self.area, for: [.shelter, .water], isTaken: true)
        asked.answer(keeping: [.shelter, .water], isCut: false)
        #expect(asked.owed(showing: [.shelter], isSearching: false, listsNothing: true) == nil, "nothing is mapped")
    }

    @Test("a kind switched off while the search was out is one the answer was cut among")
    func nearbyAsksForWhatWasCutAwayMidSearch() {
        var asked = PlacesNearbySearch()
        asked.ask(Self.area, for: [.parking, .shelter], isTaken: true)
        asked.answer(keeping: [.shelter], isCut: true)

        #expect(asked.owed(showing: [.shelter], isSearching: false, listsNothing: true) == Self.area)
    }
}
