//
//  SheetOfflineCountriesTests.swift
//  OpenHikesTests
//
//  Where *Offline Maps* lands in the sheet: on top of whatever the sheet shows
//  as *Map Modes* opens it, never twice, and with the sheet at its middle so the
//  outlines behind it are in view.
//

@testable import OpenHikes
import SwiftUI
import Testing

@MainActor
@Suite("Sheet Offline Maps")
struct SheetOfflineCountriesTests {
    @Test("from the list, Offline Maps is pushed with the map in view")
    func fromTheList() {
        let presentation = SheetPresentation(detent: SheetPresentation.compactDetent)

        presentation.showOfflineCountries()

        #expect(presentation.path == [.offlineCountries])
        #expect(presentation.detent == .medium)
    }

    @Test("over a hike, Offline Maps goes on top of it")
    func overAHike() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Ridge Line")
        let presentation = SheetPresentation(detent: .large)
        presentation.path = [.hike(hike)]

        presentation.showOfflineCountries()

        #expect(presentation.path == [.hike(hike), .offlineCountries])
        #expect(presentation.detent == .medium)
    }

    @Test("opened again from further in, it is come back to rather than pushed twice")
    func comesBack() {
        let presentation = SheetPresentation(detent: .medium)
        presentation.path = [.offlineCountries, .totals]

        presentation.showOfflineCountries()
        #expect(presentation.path == [.offlineCountries])

        presentation.showOfflineCountries()
        #expect(presentation.path == [.offlineCountries])
    }

    @Test("the list's search field raises the sheet to its full height")
    func searching() {
        let presentation = SheetPresentation(detent: .medium)
        presentation.path = [.offlineCountries]

        presentation.makeRoomToSearch()

        #expect(presentation.detent == .large)
        #expect(presentation.isFullHeight)
    }

    /// A turn of the phone builds the list again in the other host, so none of
    /// this can be the view's own state.
    @Test("the list's search, order and open countries outlive a turn, and go with the screen")
    func listOutlivesATurn() {
        let presentation = SheetPresentation(detent: .medium)
        presentation.path = [.offlineCountries]
        func kept() -> OfflineCountriesListState {
            presentation.session(for: .offlineCountries) { OfflineCountriesListState() }
        }
        let list = kept()
        list.query = "Bav"
        list.choose(.largest, over: .nearest)
        list.expanded = ["US"]

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            presentation.layout = layout
            #expect(kept() === list)
            #expect(list.query == "Bav" && list.chosenSort == .largest && list.expanded == ["US"])
        }

        presentation.path.append(.totals)
        #expect(kept() === list, "a screen pushed over it keeps it")

        presentation.path = []
        presentation.path = [.offlineCountries]
        let next = kept()
        #expect(next !== list, "the next visit opens afresh")
        #expect(next.query.isEmpty && next.chosenSort == nil && next.expanded.isEmpty)
    }
}
