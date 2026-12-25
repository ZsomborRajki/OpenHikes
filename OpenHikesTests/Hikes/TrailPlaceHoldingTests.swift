//
//  TrailPlaceHoldingTests.swift
//  OpenHikesTests
//
//  Which places a search offers beside the ones already marked, on each screen
//  that searches: a hut and its spring are two places, and a place with no
//  OpenStreetMap element is told from a found one by distance alone.
//

import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Places a hike already has")
struct TrailPlaceHoldingTests {
    private struct AnsweringSource: TrailPointSourcing {
        let answer: @Sendable () -> [TrailPlace]

        func places(near _: CommunitySearchArea, showing _: Set<TrailPlaceSymbol>) -> [TrailPlace] {
            answer()
        }
    }

    nonisolated private enum Spot {
        static let longitude = 12.98
        static let hut = 47.61
        /// Twenty meters from the hut.
        static let spring = 47.61018
        /// Forty meters from the hut.
        static let furtherOff = 47.61036
        static let line = [
            RouteCoordinate(latitude: 47.60, longitude: longitude),
            RouteCoordinate(latitude: 47.62, longitude: longitude),
        ]
        static let area = CommunitySearchArea(
            coordinate: RouteCoordinate(latitude: hut, longitude: longitude).clCoordinate,
            radiusMeters: 1500
        )
    }

    private static let everything = Set(TrailPlaceSymbol.allCases)

    nonisolated private static func found(
        _ name: String,
        _ element: String,
        _ id: Int64,
        at latitude: Double
    ) -> TrailPlace {
        TrailPlace(
            latitude: latitude,
            longitude: Spot.longitude,
            name: name,
            symbol: .shelter,
            osm: TrailPlaceOSM(elementType: element, elementID: id)
        )
    }

    /// The hut and its spring as an answer brings them, under new ids each
    /// time.
    nonisolated private static func answer() -> [TrailPlace] {
        [found("Hut", "way", 42, at: Spot.hut), found("Spring", "node", 7, at: Spot.spring)]
    }

    private static func offered(by search: HikePlacesAroundSearch, beside hike: Hike) -> [String] {
        search.candidates(showing: everything, held: hike.places).map(\.place.name)
    }

    private func hike() throws -> (Hike, ModelContext) {
        let context = try Fixture.modelContext()
        return (Fixture.hike(in: context, route: Spot.line), context)
    }

    // MARK: The rule

    @Test("only the element held is left out, not one beside it or one of its number in another type")
    func anElementIsLeftOutByItself() {
        let held = Self.found("Hut", "way", 42, at: Spot.hut)
        let found = [
            Self.found("Hut, as mapped since", "way", 42, at: Spot.furtherOff),
            Self.found("Spring", "node", 7, at: Spot.spring),
            Self.found("Hut, mapped again", "node", 42, at: Spot.hut),
        ]

        #expect(TrailPlaceHolding.unheld(found, by: [held]).map(\.name) == ["Spring", "Hut, mapped again"])
    }

    @Test("a place of the hiker's own leaves out what is found beside it, and nothing further off")
    func anOwnPlaceIsComparedByDistance() {
        let own = TrailPlace(latitude: Spot.hut, longitude: Spot.longitude, name: "Hut")
        let found = [
            Self.found("Spring", "node", 7, at: Spot.spring),
            Self.found("Bench", "node", 8, at: Spot.furtherOff),
        ]

        #expect(TrailPlaceHolding.unheld(found, by: [own]).map(\.name) == ["Bench"])
    }

    @Test("a GPX file's place is compared by distance, unless the file names its element", arguments: [
        (link: "", offered: []),
        (link: #"<link href="https://www.openstreetmap.org/way/42"/>"#, offered: ["Spring"]),
    ])
    func aFilePlaceIsComparedByWhatItNames(link: String, offered: [String]) throws {
        let file = try GPXImport.track(in: """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="OpenHikesTests" xmlns="http://www.topografix.com/GPX/1/1">
            <wpt lat="\(Spot.hut)" lon="\(Spot.longitude)"><name>Hut</name>\(link)</wpt>
            <trk><trkseg>
            <trkpt lat="47.6100" lon="12.9800"/>
            <trkpt lat="47.6110" lon="12.9800"/>
            </trkseg></trk>
        </gpx>
        """)

        #expect(file.places.map(\.name) == ["Hut"])
        #expect(TrailPlaceHolding.unheld(Self.answer(), by: file.places).map(\.name) == offered)
    }

    // MARK: The screens

    @Test("adding a hut leaves its spring on offer, in the open list and after another search")
    func addingAHutLeavesItsSpring() async throws {
        let (hike, context) = try hike()
        let source = AnsweringSource(answer: Self.answer)
        let search = HikePlacesAroundSearch()
        await search.search(along: Spot.line, from: source, showing: Self.everything).value
        let hut = try #require(search.found.first { $0.place.name == "Hut" })
        let spring = try #require(search.found.first { $0.place.name == "Spring" })

        #expect(try search.add(hut.id, showing: Self.everything, to: hike, in: context))
        #expect(Self.offered(by: search, beside: hike) == ["Spring"])

        let reopened = HikePlacesAroundSearch()
        await reopened.search(along: Spot.line, from: source, showing: Self.everything).value
        #expect(Self.offered(by: reopened, beside: hike) == ["Spring"])

        #expect(try search.add(spring.id, showing: Self.everything, to: hike, in: context))
        #expect(Self.offered(by: search, beside: hike).isEmpty)

        try HikePlaceChange.remove(id: hut.id, from: hike, in: context)
        #expect(Self.offered(by: search, beside: hike) == ["Hut"])
    }

    /// *Search This Area*, and what *Places Nearby* is handed.
    @Test("a search of an area offers the spring beside a hut on the hike")
    func anAreaOffersTheSpring() async throws {
        let (hike, context) = try hike()
        hike.addPlace(Self.found("Hut", "way", 42, at: Spot.hut), in: context)
        let finder = TrailPointFinder(source: AnsweringSource(answer: Self.answer))
        var delivered: [TrailPlace] = []
        finder.onFound { delivered = $0.places }

        #expect(finder.search(in: Spot.area, along: Spot.line, avoiding: hike.places))
        await finder.task?.value

        #expect(delivered.map(\.name) == ["Spring"])
        #expect(finder.notice == nil)
    }

    @Test("Places Nearby keeps the spring on offer once the hut beside it is added")
    func placesNearbyKeepsTheSpring() throws {
        let (hike, context) = try hike()
        let session = HikePlacesNearbySession()
        session.search.receive(TrailPointAnswer(places: Self.answer()))
        let offered = { session.search.candidates(showing: Self.everything, held: hike.places).map(\.place.name) }
        #expect(Set(offered()) == ["Hut", "Spring"])
        let hut = try #require(session.search.found.first { $0.place.name == "Hut" })

        #expect(try session.search.add(hut.id, showing: Self.everything, to: hike, in: context))

        #expect(offered() == ["Spring"])
    }

    /// The drawing goes by distance alone. A spring its search offered and it
    /// then refused would leave the tap without an answer.
    @Test("the maker's search leaves out what its drawing refuses, and says every place is held")
    func theMakersSearchAgreesWithItsDrawing() async {
        let maker = TrailDraftController(
            placeSource: AnsweringSource(answer: Self.answer),
            photos: TrailDraftPhotos(root: Scratch.path())
        )
        maker.setEditing(true)
        maker.draft.addPlaces([Self.found("Hut", "way", 42, at: Spot.hut)])
        maker.finder.regionDidSettle(
            MKCoordinateRegion(
                center: Spot.area.coordinate,
                latitudinalMeters: Spot.area.radiusMeters,
                longitudinalMeters: Spot.area.radiusMeters
            )
        )

        maker.searchNearbyPlaces()
        await maker.finder.task?.value

        #expect(maker.draft.places.map(\.name) == ["Hut"])
        #expect(maker.finder.notice == .everythingHeld)
    }
}
