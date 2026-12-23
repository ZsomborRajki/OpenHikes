//
//  MapSheetPresenterTests.swift
//  OpenHikesTests
//
//  The map screen's sheet, presented by `presentsMapSheet(_:content:)` and
//  steered by the layout reader's reports, in a real window — the arrangement
//  `OpenHikesView` has, without the rest of the screen.
//
//  The bug these hold: a launch into a window that takes the side panel
//  presented the sheet too, and took it down about a second later. The sheet
//  was asked for in the first body pass, before anything had read the window,
//  and its contents — the hikes list, its `@Query`, its rows — were built for
//  nothing beside the panel's own copy. Watched on an iPad Pro 13-inch
//  simulator; the window below is that iPad's size, and the rule never sees
//  a device, only the window's width.
//

@testable import OpenHikes
import SwiftUI
import Testing

/// What the root view does with the sheet: present it, and have the window's
/// shape read beside it.
private struct PresenterProbe: View {
    let presentation: SheetPresentation
    let metrics: SheetMetrics
    let counter: BodyCounter

    var body: some View {
        Color.clear
            .presentsMapSheet(presentation) { SheetContentProbe(counter: counter) }
            .background { SheetLayoutReader(presentation: presentation, metrics: metrics) }
    }
}

/// Stands in for `MapSheet`, and counts the times the sheet builds it.
private struct SheetContentProbe: View {
    let counter: BodyCounter

    var body: some View {
        counter.record()
        return Text(verbatim: "Sheet")
    }
}

private extension HostedWindow {
    private static let iPadWidth: CGFloat = 1032
    private static let iPadHeight: CGFloat = 1376
    static let panel = CGSize(width: iPadWidth, height: iPadHeight)

    var presentsSheet: Bool { root?.presentedViewController != nil }

    func resize(to size: CGSize) {
        window.frame = CGRect(origin: .zero, size: size)
    }
}

@MainActor
@Suite("Map sheet presenter")
struct MapSheetPresenterTests {
    private static func host(
        size: CGSize,
        presentation: SheetPresentation,
        counter: BodyCounter
    ) throws -> HostedWindow {
        try HostedWindow(
            PresenterProbe(presentation: presentation, metrics: SheetMetrics(), counter: counter),
            size: size
        )
    }

    /// The window is then narrowed to a phone's width, which must present the
    /// sheet and build its contents. That is the control that makes the zero
    /// before it mean something: the same probe, in the same window, does
    /// count a sheet that is really there.
    @Test("a launch into a panel window never presents the sheet or builds its contents")
    func panelWindowNeverPresentsTheSheet() async throws {
        let presentation = SheetPresentation()
        let counter = BodyCounter()
        let window = try Self.host(size: HostedWindow.panel, presentation: presentation, counter: counter)
        defer { window.dismiss() }

        await window.settle(until: "the window's shape was read") { presentation.layout == .sidePanel }

        #expect(window.presentsSheet == false)
        #expect(counter.count == 0, "the sheet's contents belong to the panel in this window, built once there")

        window.resize(to: HostedWindow.phone)
        await window.settle(until: "the sheet came up in a phone-wide window") {
            window.presentsSheet && counter.count > 0
        }
    }

    @Test("a phone-wide window presents the sheet once its shape is read")
    func phoneWindowPresentsTheSheet() async throws {
        let presentation = SheetPresentation()
        let counter = BodyCounter()
        let window = try Self.host(size: HostedWindow.phone, presentation: presentation, counter: counter)
        defer { window.dismiss() }

        await window.settle(until: "the sheet came up") { window.presentsSheet && counter.count > 0 }

        #expect(presentation.layout == .bottomSheet)
        #expect(presentation.isSheetPresented)
    }

    /// A rotation, or an iPhone Duo opening: the window widens past the
    /// panel's width, so the contents go to the panel and the sheet comes down.
    @Test("widening a phone-wide window takes the sheet down")
    func wideningTakesTheSheetDown() async throws {
        let presentation = SheetPresentation()
        let counter = BodyCounter()
        let window = try Self.host(size: HostedWindow.phone, presentation: presentation, counter: counter)
        defer { window.dismiss() }
        await window.settle(until: "the sheet came up") { window.presentsSheet }

        window.resize(to: HostedWindow.panel)

        await window.settle(until: "the sheet went down with the panel's layout") {
            presentation.layout == .sidePanel && !presentation.isSheetPresented && !window.presentsSheet
        }
    }

    /// The GPX document picker tears the sheet down as it closes, and SwiftUI
    /// writes that back through the binding. Where the window wants a sheet,
    /// the sheet is the whole of the app's surface, so it goes straight back up.
    @Test("a sheet taken down from under a phone-wide window is put back")
    func takenDownSheetComesBack() async throws {
        let presentation = SheetPresentation()
        let counter = BodyCounter()
        let window = try Self.host(size: HostedWindow.phone, presentation: presentation, counter: counter)
        defer { window.dismiss() }
        await window.settle(until: "the sheet came up") { window.presentsSheet }

        presentation.isSheetPresented = false

        await window.settle(until: "the sheet was put back") {
            presentation.isSheetPresented && window.presentsSheet
        }
    }
}
