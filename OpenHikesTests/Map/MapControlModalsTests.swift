//
//  MapControlModalsTests.swift
//  OpenHikesTests
//
//  Which sheet puts up what the map's own controls open: the map sheet's
//  contents, unless a place card is up over them. The map sheet is already
//  presenting the card, so a sheet asked for from under it waits until the
//  card is closed, and an alert takes the card down.
//
//  Which view really presents is resolved only by a running app, so the cards
//  themselves are `MapModesUITests`' and `MapScreenAlertUITests`'.
//

@testable import OpenHikes
import SwiftUI
import Testing

@MainActor
@Suite("Map control modals")
struct MapControlModalsTests {
    @Test("nothing is presented until a control asks")
    func startsDown() {
        let modals = MapControlModals()

        for control in MapControl.all {
            #expect(!modals.binding(control.binding(in: modals), for: .mapSheet).wrappedValue, "\(control.name)")
            #expect(!modals.binding(control.binding(in: modals), for: .card).wrappedValue, "\(control.name)")
        }
    }

    @Test("the map sheet presents each of them while no card is up")
    func theMapSheetPresents() {
        let modals = MapControlModals()

        for control in MapControl.all {
            modals[keyPath: control.flag] = true
            #expect(modals.binding(control.binding(in: modals), for: .mapSheet).wrappedValue, "\(control.name)")
        }
    }

    @Test("a card that is up presents each of them, and the map sheet stands down")
    func aCardPresentsOverItself() {
        let modals = MapControlModals()
        modals.cardDidAppear()

        for control in MapControl.all {
            modals[keyPath: control.flag] = true
            #expect(modals.binding(control.binding(in: modals), for: .card).wrappedValue, "\(control.name)")
            #expect(
                !modals.binding(control.binding(in: modals), for: .mapSheet).wrappedValue,
                "\(control.name): a sheet would wait for the card to close, and an alert would take it down"
            )
        }
    }

    @Test("once the card has gone, the map sheet presents again")
    func theMapSheetTakesOverAgain() {
        let modals = MapControlModals()
        modals.cardDidAppear()
        modals.cardDidDisappear()

        modals.showsLocationAccess = true
        #expect(modals.isPresenter(.mapSheet))
        #expect(modals.binding(Bindable(modals).showsLocationAccess, for: .mapSheet).wrappedValue)
    }

    @Test("a card that goes twice is counted once")
    func theCountNeverGoesBelowNone() {
        let modals = MapControlModals()
        modals.cardDidAppear()
        modals.cardDidDisappear()
        modals.cardDidDisappear()
        modals.cardDidAppear()

        #expect(!modals.isPresenter(.mapSheet), "one card is up")
    }

    @Test("over a card, Offline Maps closes the card and opens once it has gone")
    func offlineMapsOverACard() {
        let modals = MapControlModals()
        var opened = 0
        modals.onOpenOfflineMaps { opened += 1 }
        modals.cardDidAppear()
        modals.showsMapModes = true

        modals.dismissMapModesOpeningOfflineMaps()
        modals.mapModesDidDismiss()
        #expect(modals.isClosingCard)
        #expect(opened == 0, "a push under the card lands behind it")

        modals.cardDidDisappear()
        #expect(opened == 1)
        #expect(!modals.isClosingCard)
    }

    @Test("Map Modes closed any other way over a card leaves the card up")
    func closingMapModesOverACard() {
        let modals = MapControlModals()
        var opened = 0
        modals.onOpenOfflineMaps { opened += 1 }
        modals.cardDidAppear()
        modals.showsMapModes = true

        modals.showsMapModes = false
        modals.mapModesDidDismiss()
        #expect(!modals.isClosingCard)

        modals.cardDidDisappear()
        #expect(opened == 0)
    }

    @Test("with no card up, Offline Maps opens as Map Modes goes")
    func offlineMapsWithNoCard() {
        let modals = MapControlModals()
        var opened = 0
        modals.onOpenOfflineMaps { opened += 1 }
        modals.showsMapModes = true

        modals.dismissMapModesOpeningOfflineMaps()
        modals.mapModesDidDismiss()

        #expect(opened == 1)
        #expect(!modals.isClosingCard)
    }

    @Test("closing one, from either presenter, lowers its flag and no other")
    func aBindingWritesItsFlag() {
        let modals = MapControlModals()
        modals.cardDidAppear()
        modals.showsMapModes = true
        modals.showsLocationAccess = true

        modals.binding(Bindable(modals).showsLocationAccess, for: .card).wrappedValue = false
        #expect(!modals.showsLocationAccess)
        #expect(modals.showsMapModes, "closing the alert leaves Map Modes asked for")

        modals.cardDidDisappear()
        modals.binding(Bindable(modals).showsMapModes, for: .mapSheet).wrappedValue = false
        #expect(!modals.showsMapModes)
    }
}

/// One of what the map's controls open, and the flag its control raises.
struct MapControl {
    let name: String
    let flag: ReferenceWritableKeyPath<MapControlModals, Bool>

    static let all = [
        Self(name: "Map Modes", flag: \.showsMapModes),
        Self(name: "the location alert", flag: \.showsLocationAccess),
        Self(name: "the forecast", flag: \.showsWeatherDetail),
    ]

    func binding(in modals: MapControlModals) -> Binding<Bool> {
        Bindable(modals)[dynamicMember: flag]
    }
}
