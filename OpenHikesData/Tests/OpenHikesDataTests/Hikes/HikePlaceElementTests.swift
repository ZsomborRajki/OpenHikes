//
//  HikePlaceElementTests.swift
//  OpenHikesDataTests
//
//  Which of a hike's places is the OpenStreetMap element a search found again.
//

import Foundation
import OpenHikesData
import SwiftData
import Testing

@Suite("The place a hike has for an OpenStreetMap element")
struct HikePlaceElementTests {
    /// Everything stands at one spot: only the element tells the places apart.
    private static func place(_ name: String, _ element: TrailPlaceOSM? = nil) -> TrailPlace {
        TrailPlace(
            latitude: Fixture.ridgeRoute[0].latitude,
            longitude: Fixture.ridgeRoute[0].longitude,
            name: name,
            osm: element
        )
    }

    @Test("the place of the same type and number is the one, whatever else is known of it")
    func theSameElementIsFound() throws {
        let context = try Fixture.modelContext()
        let hike = Hike(title: "Ridge Loop", distanceMeters: 0, route: [])
        context.insert(hike)
        let own = Self.place("Bench")
        let spring = Self.place("Spring", TrailPlaceOSM(elementType: "node", elementID: 42))
        let hut = Self.place("Hut", TrailPlaceOSM(elementType: "way", elementID: 42))
        for place in [own, spring, hut] {
            #expect(hike.addPlace(place, in: context))
        }

        let again = Self.place(
            "Hütte",
            TrailPlaceOSM(
                elementType: "way",
                elementID: 42,
                facts: [TrailPlaceFact(kind: .elevation, value: "1638")]
            )
        )

        #expect(hike.place(sameElementAs: again)?.id == hut.id)
        #expect(!hike.addPlace(again, in: context))
        #expect(hike.places.count == 3)
        #expect(hike.place(sameElementAs: own) == nil, "a place the hiker made is no element")
        let elsewhere = Self.place("Hut", TrailPlaceOSM(elementType: "way", elementID: 43))
        #expect(hike.place(sameElementAs: elsewhere) == nil)
    }
}
