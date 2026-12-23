//
//  SheetDrawnRouteTests.swift
//  OpenHikesTests
//
//  What a tap on the selected hike's line on the map opens: that hike's screen,
//  with the sheet at its middle detent, and as a jump and not a step deeper. At
//  the compact detent, which shows the search field alone, the screen would be
//  open and out of sight.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

@MainActor
@Suite("Sheet drawn route")
struct SheetDrawnRouteTests {
    @Test("tapping the drawn route opens its hike")
    func aTapOpensTheHike() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Ridge Line")
        let presentation = SheetPresentation(detent: .medium)

        presentation.showDrawnRoute(hike)

        #expect(presentation.path == [.hike(hike)])
    }

    @Test("a tap from the search state raises the sheet to the middle detent")
    func aTapRaisesACompactSheet() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Ridge Line")
        let presentation = SheetPresentation(detent: SheetPresentation.compactDetent)

        presentation.showDrawnRoute(hike)

        #expect(presentation.detent == .medium)
        #expect(presentation.path == [.hike(hike)])
    }

    /// A sheet at `.large` covers the map the thumb just landed on.
    @Test("a tap from a full-height sheet drops it to the middle detent")
    func aTapDropsAFullHeightSheet() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Ridge Line")
        let presentation = SheetPresentation(detent: .large)

        presentation.showDrawnRoute(hike)

        #expect(presentation.detent == .medium)
    }

    /// The selected hike's line stays on the map while somebody else's preview is
    /// up, so it can be tapped there.
    @Test("a tap replaces whatever screen was up")
    func aTapReplacesTheStack() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Ridge Line")
        let presentation = SheetPresentation(detent: .medium)
        presentation.path = [.communityHike(.stub(id: "pilis"))]

        presentation.showDrawnRoute(hike)

        #expect(presentation.path == [.hike(hike)])
    }

    @Test("tapping the line of the open hike changes nothing")
    func aRepeatedTapDoesNothing() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Ridge Line")
        let presentation = SheetPresentation(detent: .medium)

        presentation.showDrawnRoute(hike)
        presentation.showDrawnRoute(hike)

        #expect(presentation.path == [.hike(hike)])
    }

    /// The map is up before the view that owns the stack has appeared.
    @Test("a tap before the sheet has claimed the line does nothing")
    func aTapWithoutAHandlerDoesNothing() {
        DrawnRouteTap().open()
    }

    @Test("the claimed handler is what a tap runs")
    func theClaimedHandlerRuns() {
        let tap = DrawnRouteTap()
        var opened = 0
        tap.onOpen { opened += 1 }

        tap.open()

        #expect(opened == 1)
    }
}
