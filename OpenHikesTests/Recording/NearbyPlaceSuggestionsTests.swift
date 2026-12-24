//
//  NearbyPlaceSuggestionsTests.swift
//  OpenHikesTests
//
//  What the recording screen's *Add Place* offers from OpenStreetMap: what is
//  within reach of where the hiker stands, nearest first, and which of it the
//  walk already has.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Nearby place suggestions")
struct NearbyPlaceSuggestionsTests {
    private static let here = CLLocationCoordinate2D(latitude: 47.61, longitude: 12.98)

    private static func place(
        _ id: Int64,
        metersNorth: Double,
        type: String = "node",
        name: String = "",
        facts: [TrailPlaceFact] = []
    ) -> TrailPlace {
        TrailPlace(
            latitude: here.latitude + metersNorth / RouteGeometry.metersPerDegreeLatitude,
            longitude: here.longitude,
            name: name,
            symbol: .shelter,
            osm: TrailPlaceOSM(elementType: type, elementID: id, facts: facts)
        )
    }

    @Test("what is within reach is offered, nearest first")
    func nearestFirstWithinReach() {
        let near = Self.place(1, metersNorth: 20)
        let nearer = Self.place(2, metersNorth: 5)
        let far = Self.place(3, metersNorth: NearbyPlaceSuggestions.matchRadiusMeters + 50)

        let offered = NearbyPlaceSuggestions.suggestions(from: [near, far, nearer], around: Self.here, held: [])

        #expect(offered.map(\.row.place.osm?.elementID) == [2, 1])
    }

    @Test("an element the walk already has keeps its place on the list, marked, and its neighbour is offered")
    func heldElementIsMarked() {
        let hut = Self.place(1, metersNorth: 10)
        let spring = Self.place(2, metersNorth: 12)

        let offered = NearbyPlaceSuggestions.suggestions(from: [spring, hut], around: Self.here, held: [hut])

        #expect(offered.map(\.row.place.osm?.elementID) == [1, 2])
        #expect(offered.map(\.isAdded) == [true, false])
    }

    @Test("a place is marked from the moment it is added, and offered again once it is removed")
    func addedAndRemovedAgain() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let hut = Self.place(1, metersNorth: 10)
        func marks() -> [Bool] {
            NearbyPlaceSuggestions.suggestions(from: [hut], around: Self.here, held: hike.places).map(\.isAdded)
        }
        #expect(marks() == [false])

        try HikePlaceChange.add(hut, to: hike, in: context)
        #expect(marks() == [true])

        try HikePlaceChange.remove(id: hut.id, from: hike, in: context)
        #expect(marks() == [false])
    }

    /// A place the hiker made is not the map's, wherever it stands.
    @Test("a place of the hiker's own at the same spot neither marks the mapped one nor joins the list")
    func ownPlaceMarksNothing() {
        let hut = Self.place(1, metersNorth: 0, name: "Hut")
        let own = TrailPlace(coordinate: Self.here, name: "Hut", symbol: .shelter)

        let offered = NearbyPlaceSuggestions.suggestions(from: [hut], around: Self.here, held: [own])

        #expect(offered.map(\.row.place.osm?.elementID) == [1])
        #expect(offered.map(\.isAdded) == [false])
    }

    @Test("one element answered twice is offered once, and a place with no element is not a suggestion")
    func duplicatesAndHandMadeAreLeftOut() {
        let hut = Self.place(1, metersNorth: 10)
        let handMade = TrailPlace(coordinate: Self.here, name: "Mine")

        let offered = NearbyPlaceSuggestions.suggestions(from: [hut, hut, handMade], around: Self.here, held: [])

        #expect(offered.count == 1)
    }

    // MARK: One of each element

    /// The copy kept is the first answered, not the nearest: keeping the
    /// nearer repeats would offer A before C.
    @Test("repeats keep the first answer for each element")
    func repeatsKeepFirstAnswer() {
        let found = [
            Self.place(1, metersNorth: 30, name: "A"),
            Self.place(2, metersNorth: 10, name: "B"),
            Self.place(1, metersNorth: 5, name: "A again"),
            Self.place(3, metersNorth: 20, name: "C"),
            Self.place(2, metersNorth: 1, name: "B again"),
        ]

        let offered = NearbyPlaceSuggestions.suggestions(from: found, around: Self.here, held: [])

        #expect(offered.map(\.row.place.name) == ["B", "C", "A"])
    }

    /// An element is claimed before its distance is measured, so a first
    /// answer out of reach is not followed by a second chance from a later
    /// copy. This pins the order of the checks: a nearer copy winning would be
    /// a decision of its own, not a side effect of how the list is filtered.
    @Test("an element's first answer is the one measured, even out of reach")
    func firstAnswerOutOfReachClaimsTheElement() {
        let found = [
            Self.place(1, metersNorth: NearbyPlaceSuggestions.matchRadiusMeters + 50, name: "Far"),
            Self.place(1, metersNorth: 10, name: "Near"),
            Self.place(2, metersNorth: 20, name: "Other"),
        ]

        let offered = NearbyPlaceSuggestions.suggestions(from: found, around: Self.here, held: [])

        #expect(offered.map(\.row.place.name) == ["Other"])
    }

    @Test("a node and a way with the same number are two elements")
    func elementTypeIsPartOfTheElement() {
        let node = Self.place(7, metersNorth: 10, type: "node", name: "Node")
        let way = Self.place(7, metersNorth: 12, type: "way", name: "Way")
        let relation = Self.place(7, metersNorth: 14, type: "relation", name: "Relation")

        let offered = NearbyPlaceSuggestions.suggestions(
            from: [node, way, relation],
            around: Self.here,
            held: [Self.place(7, metersNorth: 0, type: "way")]
        )

        #expect(offered.map(\.row.place.name) == ["Node", "Way", "Relation"])
        #expect(offered.map(\.isAdded) == [false, true, false])
    }

    /// An element is its type and number, not what the map says about it. The
    /// walk's copy of the hut was read when it was marked, and the map may call
    /// the hut something else today; a repeat that says more is still a repeat.
    @Test("what the map says about an element does not make it another one")
    func factsAreNotPartOfTheElement() {
        let water = [TrailPlaceFact(kind: .drinkingWater, value: "yes")]
        var marked = Self.place(1, metersNorth: 10, name: "Hut")
        marked.symbol = .camp
        let found = [
            Self.place(1, metersNorth: 10, name: "New Hut", facts: water),
            Self.place(2, metersNorth: 12, name: "Spring"),
            Self.place(2, metersNorth: 12, name: "Spring again", facts: water),
        ]

        let offered = NearbyPlaceSuggestions.suggestions(from: found, around: Self.here, held: [marked])

        #expect(offered.map(\.row.place.name) == ["New Hut", "Spring"])
        #expect(offered.map(\.isAdded) == [true, false])
    }

    /// The hut and its spring mapped on the same spot are two things to
    /// choose from, offered in the order they were answered.
    @Test("two elements at one spot are both offered, in the order answered")
    func samePositionIsNotSameElement() {
        let hut = Self.place(1, metersNorth: 10, name: "Hut")
        let spring = Self.place(2, metersNorth: 10, name: "Spring")

        let offered = NearbyPlaceSuggestions.suggestions(from: [hut, spring], around: Self.here, held: [])
        let reversed = NearbyPlaceSuggestions.suggestions(from: [spring, hut], around: Self.here, held: [])

        #expect(offered.map(\.row.place.name) == ["Hut", "Spring"])
        #expect(reversed.map(\.row.place.name) == ["Spring", "Hut"])
    }

    @Test("of two elements at one spot, only the one on the walk is marked, and neither moves")
    func samePositionMarksOnlyTheHeldElement() {
        let hut = Self.place(1, metersNorth: 10, name: "Hut")
        let spring = Self.place(2, metersNorth: 10, name: "Spring")

        let offered = NearbyPlaceSuggestions.suggestions(from: [spring, hut], around: Self.here, held: [hut])

        #expect(offered.map(\.row.place.name) == ["Spring", "Hut"])
        #expect(offered.map(\.isAdded) == [false, true])
    }

    /// Equally near, the first answered are offered and the rest are cut,
    /// whatever their numbers.
    @Test("among equally near elements, the first answered make the list")
    func equallyNearKeepAnswerOrder() {
        let found = (1...12).reversed().map { Self.place(Int64($0), metersNorth: 10) }

        let offered = NearbyPlaceSuggestions.suggestions(from: found, around: Self.here, held: [])

        #expect(offered.compactMap(\.row.place.osm?.elementID) == Array((5...12).reversed()))
    }

    @Test("repeats do not use up the short list")
    func repeatsDoNotSpendTheCap() {
        let repeats = Array(repeating: Self.place(1, metersNorth: 1), count: 20)
        let others = (2...20).map { Self.place(Int64($0), metersNorth: Double($0)) }
        let cap = Int64(NearbyPlaceSuggestions.maximumSuggestions)

        let offered = NearbyPlaceSuggestions.suggestions(from: repeats + others, around: Self.here, held: [])

        #expect(offered.compactMap(\.row.place.osm?.elementID) == Array(1...cap))
    }

    /// The walk has the nearest three, the first after the last that is
    /// offered, and the farthest. The list ends before the next that could be
    /// added, so only the farthest is off it.
    @Test("held elements do not use up the short list")
    func heldElementsDoNotSpendTheCap() {
        let found = (1...20).map { Self.place(Int64($0), metersNorth: Double($0)) }
        let cap = NearbyPlaceSuggestions.maximumSuggestions

        let offered = NearbyPlaceSuggestions.suggestions(
            from: found,
            around: Self.here,
            held: Array(found.prefix(3)) + [found[3 + cap], found[19]]
        )

        #expect(offered.compactMap(\.row.place.osm?.elementID) == Array(1...Int64(4 + cap)))
        #expect(
            offered.map(\.isAdded)
                == Array(repeating: true, count: 3) + Array(repeating: false, count: cap) + [true]
        )
    }

    // MARK: The finder

    @Test("the live answer replaces what the device had")
    func liveAnswerReplacesStored() async {
        let stored = Self.place(1, metersNorth: 10)
        let live = Self.place(2, metersNorth: 12)
        let finder = NearbyPlaceFinder()

        let source = NearbySource(stored: [stored], live: [live])
        await finder.start(around: Self.here, held: [], from: source).value

        #expect(finder.suggestions.map(\.row.place.osm?.elementID) == [2])
        #expect(finder.phase == .found)
    }

    @Test("an empty list is an answer only once the search has been answered")
    func emptyListWaitsForTheAnswer() async {
        let finder = NearbyPlaceFinder()
        #expect(finder.phase == .idle)

        let search = finder.start(around: Self.here, held: [], from: NearbySource())
        #expect(finder.phase == .searching)

        await search.value
        #expect(finder.phase == .found)
        #expect(finder.suggestions.isEmpty)
    }

    @Test(
        "a refused search with nothing stored is a refusal and not an answer of nothing, until it is asked again",
        arguments: [
            (URLError(.notConnectedToInternet), .unavailable),
            (TrailGraphProviderError.server(statusCode: NearbySource.gatewayTimeout), .busy),
            (TrailGraphProviderError.rateLimited(retryAfter: 60), .rateLimited(retryAfter: 60)),
            // From below, of a search nobody withdrew.
            (URLError(.cancelled), .unavailable),
        ] as [(any Error, CuratedTrailOutage)]
    )
    func refusalWithNothingStored(error: any Error, outage: CuratedTrailOutage) async {
        let finder = NearbyPlaceFinder()

        await finder.start(around: Self.here, held: [], from: NearbySource(refusal: error)).value
        #expect(finder.suggestions.isEmpty)
        #expect(finder.phase == .failed(outage))

        let again = finder.start(around: Self.here, held: [], from: NearbySource())
        #expect(finder.phase == .searching)
        await again.value
        #expect(finder.phase == .found)
    }

    @Test("a refused search leaves what the device had, and says why")
    func refusalKeepsStored() async {
        let stored = Self.place(1, metersNorth: 10)
        let finder = NearbyPlaceFinder()

        let refusal = TrailGraphProviderError.server(statusCode: NearbySource.gatewayTimeout)
        let source = NearbySource(stored: [stored], refusal: refusal)
        await finder.start(around: Self.here, held: [], from: source).value

        #expect(finder.suggestions.map(\.row.place.osm?.elementID) == [1])
        #expect(finder.phase == .failed(.busy))
    }

    @Test(
        "a spot whose only place is on the walk has nothing to add, and is not a spot with nothing mapped",
        arguments: [nil, URLError(.notConnectedToInternet)]
    )
    func onlyHeldPlacesFound(refusal: URLError?) async {
        let hut = Self.place(1, metersNorth: 10)
        let finder = NearbyPlaceFinder()

        let source = NearbySource(stored: [hut], live: [hut], refusal: refusal)
        await finder.start(around: Self.here, held: [hut], from: source).value

        #expect(finder.suggestions.map(\.isAdded) == [true])
        #expect(!finder.offersPlace)
        #expect(finder.phase == (refusal == nil ? .found : .failed(.unavailable)))
    }

    @Test("a list with a place to add offers one, whatever else on it the walk has")
    func offersThePlaceTheWalkLacks() async {
        let hut = Self.place(1, metersNorth: 10)
        let spring = Self.place(2, metersNorth: 12)
        let finder = NearbyPlaceFinder()
        #expect(!finder.offersPlace)

        await finder.start(around: Self.here, held: [hut], from: NearbySource(live: [hut, spring])).value

        #expect(finder.offersPlace)
    }

    @Test("the list is short")
    func listIsCapped() {
        let many = (1...20).map { Self.place(Int64($0), metersNorth: Double($0)) }
        let offered = NearbyPlaceSuggestions.suggestions(from: many, around: Self.here, held: [])
        #expect(offered.count == NearbyPlaceSuggestions.maximumSuggestions)
    }
}

/// Answers from the device with `stored`, and from the network with `live` or
/// with `refusal`.
private struct NearbySource: TrailPointSourcing {
    /// What a gateway in front of a busy Overpass answers with.
    static let gatewayTimeout = 504

    var stored: [TrailPlace] = []
    var live: [TrailPlace] = []
    var refusal: (any Error)?

    func places(near _: CommunitySearchArea, showing _: Set<TrailPlaceSymbol>) throws -> [TrailPlace] {
        if let refusal { throw refusal }
        return live
    }

    func cachedPlaces(
        near _: CommunitySearchArea,
        showing _: Set<TrailPlaceSymbol>,
        limit _: Int
    ) -> [TrailPlace] {
        stored
    }
}
