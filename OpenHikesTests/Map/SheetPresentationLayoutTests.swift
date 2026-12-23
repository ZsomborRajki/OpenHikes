//
//  SheetPresentationLayoutTests.swift
//  OpenHikesTests
//
//  The sheet's contents are drawn in two shapes, and ``SheetPresentation`` is
//  where the difference is resolved, so that the screens inside never ask.
//
//  A panel is never compact, always full height and at no detent, but the
//  stored detent survives the visit, because rotating back has to put the
//  sheet where the hiker left it. `OrientationUITests` has the whole of it in
//  a running app.
//

@testable import OpenHikes
import SwiftUI
import Testing

@MainActor
@Suite("Sheet presentation layout")
struct SheetPresentationLayoutTests {
    @Test("a side panel is never compact, whatever detent the sheet rested at")
    func sidePanelIsNeverCompact() {
        let presentation = SheetPresentation(detent: SheetPresentation.compactDetent)
        #expect(presentation.isCompact, "precondition: the sheet was at its smallest detent")

        presentation.layout = .sidePanel

        #expect(presentation.isCompact == false)
        #expect(presentation.isFullHeight, "a panel fills its side of the screen")
        #expect(presentation.isAtMiddleDetent == false, "and rests at no detent")
    }

    @Test("rotating back restores the height the sheet was left at")
    func rotatingBackRestoresTheDetent() {
        let presentation = SheetPresentation(detent: .medium)

        presentation.layout = .sidePanel
        presentation.layout = .bottomSheet

        #expect(presentation.detent == .medium)
        #expect(presentation.isAtMiddleDetent)
        #expect(presentation.isFullHeight == false)
    }

    /// The full-height policy goes on working in a panel — a photo opened in
    /// landscape still takes the sheet's height on the way back to portrait —
    /// but none of it is visible while the panel is up.
    @Test("a detent written while the panel is up is kept, not published")
    func detentWrittenInThePanelIsKept() {
        let presentation = SheetPresentation(detent: SheetPresentation.compactDetent)
        presentation.layout = .sidePanel

        presentation.detent = .medium

        #expect(presentation.isAtMiddleDetent == false, "still no detent to be at")
        #expect(presentation.isFullHeight, "still the whole height")
        presentation.layout = .bottomSheet
        #expect(presentation.isAtMiddleDetent, "and the sheet comes back at the new height")
    }

    /// Nothing knows the window's shape until the layout reader's first
    /// report.
    @Test("the sheet stays down until the window's shape is known, and down in a panel window")
    func sheetWaitsForTheWindowsShape() {
        let panelWindow = SheetPresentation()
        #expect(panelWindow.isSheetPresented == false, "nothing knows the window's shape yet")
        panelWindow.layout = .sidePanel
        #expect(panelWindow.isSheetPresented == false)

        let uprightPhone = SheetPresentation()
        #expect(uprightPhone.isSheetPresented == false)
        uprightPhone.layout = .bottomSheet
        #expect(uprightPhone.isSheetPresented, "a report of the shape it started in still raises it")
    }

    /// A rotation is the presenter's to follow, one update after the panel is
    /// drawn, and never this setter's: taken down in the same write as the
    /// layout, a card open over the contents went with the sheet. See
    /// `MapSheetPresenter.swift`; `MapSheetPresenterTests` turns a window.
    @Test("only the first report decides; a rotation is left to the presenter")
    func onlyTheFirstReportDecides() {
        let presentation = SheetPresentation()
        presentation.layout = .bottomSheet

        presentation.layout = .sidePanel

        #expect(presentation.isSheetPresented, "the setter must not take the sheet down with the layout")
    }

    @Test("the sheet's own flags are unchanged by a layout it never leaves")
    func bottomSheetFlagsAreUnchanged() {
        let presentation = SheetPresentation(detent: .large)

        #expect(presentation.isFullHeight)
        #expect(presentation.isCompact == false)

        presentation.detent = SheetPresentation.compactDetent

        #expect(presentation.isCompact)
        #expect(presentation.isFullHeight == false)
    }
}
