//
//  PreviewAttributionTests.swift
//  OpenHikesTests
//
//  What the credit line along the foot of *Map Modes* says: the selected
//  map's credits as the map draws them, then every other source the sheet
//  shows a picture of — the cards, and the *Hiking Routes* pictures — each
//  party once.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Preview attribution")
struct PreviewAttributionTests {
    private static func footer(selected: TileProvider, showsHikingRoutes: Bool = false) -> TileAttribution {
        TileAttribution.mapModes(selected: selected, showsHikingRoutes: showsHikingRoutes, cards: TileProvider.all)
    }

    /// A sixth map arriving in the catalog gets a card, so it has to arrive
    /// credited too — whichever map is selected when its card is drawn.
    @Test("every card's provider is credited, whichever map is selected", arguments: TileProvider.all)
    func everyCardIsCredited(selected: TileProvider) {
        let footer = Self.footer(selected: selected)
        for credit in TileProvider.all.flatMap(\.attribution.credits) {
            #expect(
                footer.credits.contains { $0.url == credit.url && ($0.url != nil || $0.title == credit.title) },
                "\(credit.plainText) is drawn on a card and not credited under \(selected.name)"
            )
        }
    }

    @Test("the selected map's parties lead in the map's order", arguments: TileProvider.all, [false, true])
    func selectedMapLeads(selected: TileProvider, showsHikingRoutes: Bool) throws {
        let drawn = try #require(TileAttribution.drawn(
            base: selected.attribution,
            layer: TileLayer.shown(isOn: showsHikingRoutes)?.attribution
        ))
        let footer = Self.footer(selected: selected, showsHikingRoutes: showsHikingRoutes)
        let leading = Array(footer.credits.prefix(drawn.credits.count))
        #expect(leading.map(\.url) == drawn.credits.map(\.url))
        #expect(leading.map(\.compactTitle) == drawn.credits.map(\.compactTitle))
    }

    /// Five maps and the routes' pictures credit OpenStreetMap between them,
    /// and both Apple entries credit Apple; named once each, with the landcover
    /// the OpenHikes maps draw and the heights the terrain maps' cards are
    /// shaded from, the line is the four parties.
    @Test("over OpenStreetMap, each party is named once")
    func eachPartyOnce() {
        let footer = Self.footer(selected: .openStreetMap)
        #expect(footer.credits.map(\.title) == [
            "OpenStreetMap contributors", "ESA WorldCover", "Copernicus DEM", "Apple",
        ])
    }

    /// The *Hiking Routes* pictures are OpenStreetMap's map, one with the
    /// layer over it, whichever of the two is chosen: so with no card drawn
    /// at all, under Apple's map, the line still credits OpenStreetMap, once.
    @Test("the routes' pictures are credited once, with the layer on or off", arguments: [false, true])
    func routesPicturesAreCredited(showsHikingRoutes: Bool) {
        let footer = TileAttribution.mapModes(selected: .appleMaps, showsHikingRoutes: showsHikingRoutes, cards: [])
        let openStreetMap = footer.credits.filter { $0.url == TileAttribution.Credit.openStreetMap.url }
        #expect(openStreetMap == [.openStreetMap])
    }

    @Test("a card that is not drawn is not credited")
    func undrawnCardIsNotCredited() {
        let footer = TileAttribution.mapModes(
            selected: .openStreetMap,
            showsHikingRoutes: false,
            cards: TileProvider.all.filter { $0.relief == nil }
        )
        #expect(!footer.credits.contains(.copernicus))
    }

    @Test("with no cards drawn the credits are unchanged", arguments: TileProvider.all)
    func noPreviewsLeavesTheCredits(provider: TileProvider) {
        #expect(provider.attribution.including(previews: []) == provider.attribution)
    }
}
