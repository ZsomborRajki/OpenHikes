//
//  TrailPlaceCardTests.swift
//  OpenHikesTests
//
//  What the maker's place card writes, apart from the card: a coordinate the
//  way Apple Maps spells it, the link a shared place opens, and OpenStreetMap's
//  facts in the hiker's words.
//
//  The coordinate's digits are formatted in the reader's locale, and this
//  machine and CI do not share one, so the text is checked by its hemispheres
//  and its shape rather than by a spelled-out number.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Trail place card")
struct TrailPlaceCardTests {
    private static let bartholomae = CLLocationCoordinate2D(latitude: 47.55412, longitude: 12.9731)

    @Test("A coordinate is written with its hemispheres, never a minus sign", arguments: [
        (CLLocationCoordinate2D(latitude: 47.5, longitude: 12.9), String(localized: "N"), String(localized: "E")),
        (CLLocationCoordinate2D(latitude: -33.9, longitude: 18.4), String(localized: "S"), String(localized: "E")),
        (CLLocationCoordinate2D(latitude: 40.7, longitude: -74.0), String(localized: "N"), String(localized: "W")),
        (CLLocationCoordinate2D(latitude: -22.9, longitude: -43.2), String(localized: "S"), String(localized: "W")),
    ])
    func coordinateHemispheres(_ coordinate: CLLocationCoordinate2D, north: String, east: String) {
        let text = TrailPlaceCoordinates.text(coordinate)
        #expect(!text.contains("-"))
        #expect(text.contains("° \(north),"))
        #expect(text.hasSuffix("° \(east)"))
    }

    /// What the card's Wikipedia section is asked for — see
    /// ``TrailPlaceFactsAndLocation``. A place the hiker made has no element,
    /// and so no item.
    @Test("A place's card carries the Wikidata item its element names")
    func aCardCarriesItsWikidataItem() {
        let summit = CLLocationCoordinate2D(latitude: 47.5546, longitude: 12.9223)
        let linked = TrailPlace(
            coordinate: summit,
            name: "Watzmann",
            symbol: .summit,
            osm: TrailPlaceOSM(elementType: "node", elementID: 26_862_633, wikidata: "Q163919")
        )
        let own = TrailPlace(coordinate: summit, name: "Lunch")

        #expect(HikePlaceCard(row: TrailPlaceRow(place: linked)).wikidataItem == "Q163919")
        #expect(HikePlaceCard(row: TrailPlaceRow(place: own)).wikidataItem == nil)
    }

    @Test("A shared place links to Apple Maps at the spot, under its name")
    func mapsLink() throws {
        let url = TrailPlaceCoordinates.mapsURL(Self.bartholomae, named: "St. Bartholomä")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))

        #expect(components.scheme == "https")
        #expect(components.host == "maps.apple.com")
        let items = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) }
        )
        #expect(items["ll"] == "47.55412,12.9731")
        #expect(items["q"] == "St. Bartholomä")
    }

    @Test("A place is shared as its name, its address where there is one, and its coordinates")
    func sharedWords() {
        let coordinates = TrailPlaceCoordinates.text(Self.bartholomae)
        func shared(address: String?) -> String {
            TrailPlaceShareButton(
                title: "St. Bartholomä",
                coordinate: Self.bartholomae,
                identifier: "share",
                address: address
            ).message
        }

        #expect(shared(address: nil) == "St. Bartholomä\n\(coordinates)")
        #expect(shared(address: "Schönau am Königssee") == "St. Bartholomä\nSchönau am Königssee\n\(coordinates)")
    }

    @Test("A place's distance is drawn short, and said to VoiceOver in words")
    func aPlacesDistanceIsSaidInWords() {
        let drawn = TrailPlaceCard.subtitle(kind: "Spring", distance: 5400)
        let spoken = TrailPlaceCard.subtitle(kind: "Spring", distance: 5400, isSpoken: true)

        #expect(drawn == "Spring · \(HikeFormat.length(5400)) along the route")
        #expect(spoken == "Spring, \(HikeFormat.spokenLength(5400)) along the route")
    }

    @Test("An OpenStreetMap elevation is shown in the reader's unit")
    func elevationInTheReadersUnit() {
        let fact = TrailPlaceFact(kind: .elevation, value: "1250 m")
        let expected = HikeFormat.elevation(1250)

        #expect(fact.displayValue == expected)
        #expect(TrailPlaceFact(kind: .elevation, value: "1250").displayValue == expected)
        #expect(fact.spokenValue == HikeFormat.spokenElevation(1250))
    }

    @Test("An elevation that is not a number is shown as written")
    func unreadableElevation() {
        let fact = TrailPlaceFact(kind: .elevation, value: "about 1200")
        #expect(fact.displayValue == "about 1200")
        #expect(fact.spokenValue == nil)
    }

    @Test("OpenStreetMap's yes and no are words, whatever their case", arguments: [
        TrailPlaceFact.Kind.drinkingWater, .fee,
    ])
    func yesAndNo(_ kind: TrailPlaceFact.Kind) {
        #expect(TrailPlaceFact(kind: kind, value: "YES").displayValue == String(localized: "Yes"))
        #expect(TrailPlaceFact(kind: kind, value: "no").displayValue == String(localized: "No"))
        #expect(TrailPlaceFact(kind: kind, value: "customers").displayValue == "customers")
    }

    @Test("Any other fact is shown exactly as it was tagged")
    func otherFactsAsWritten() {
        #expect(TrailPlaceFact(kind: .openingHours, value: "Mo-Su 09:00-17:00").displayValue == "Mo-Su 09:00-17:00")
        #expect(TrailPlaceFact(kind: .access, value: "yes").displayValue == "yes")
    }

    @Test("Every fact the card can show has a label of its own")
    func labelsAreDistinct() {
        let labels = TrailPlaceFact.Kind.allCases.map(\.label)
        #expect(labels.allSatisfy { !$0.isEmpty })
        #expect(Set(labels).count == labels.count)
    }
}
