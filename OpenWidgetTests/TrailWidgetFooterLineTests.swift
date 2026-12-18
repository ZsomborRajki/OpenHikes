//
//  TrailWidgetFooterLineTests.swift
//  OpenWidgetTests
//
//  The Trail widget's bottom line as it is laid out, which its words alone
//  cannot say: what the line does in a width too narrow for it. The line
//  gives up its arrival first, and the form it is left with is drawn whether
//  it fits or not, so that form has to keep to the width it is given. A lead
//  that held its own size ran out of a small widget in the languages that
//  say "left" at length. And how tall the line stands, which is what a
//  recording's trace has to stop above.
//

import SwiftUI
import Testing

@Suite("Trail widget footer line")
@MainActor
struct TrailWidgetFooterLineTests {
    /// A small widget on the narrowest phone, less its padding.
    private static let width: CGFloat = 124

    /// Ukrainian, paused, with hours in it: as long as the line gets.
    private static let longLead = TrailWidgetFooter(
        lead: .text("Залишилося 12 год 55 хв"),
        isPaused: true,
        arrival: nil,
        metric: nil,
        spoken: []
    )

    /// How wide `view` is drawn when it is offered `width`.
    private static func drawnWidth(of view: some View, offered width: CGFloat?) throws -> CGFloat {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return try #require(renderer.uiImage).size.width
    }

    @Test("a lead too long for the line keeps to the width it is given")
    func longLeadStaysInside() throws {
        let line = TrailWidgetFooterLine(footer: Self.longLead, onMap: false)
        // Not a test of a lead that fits anyway: at its own size this one
        // is wider than the line.
        #expect(try Self.drawnWidth(of: line.fixedSize(), offered: nil) > Self.width)
        #expect(try Self.drawnWidth(of: line, offered: Self.width) <= Self.width)
    }

    /// The trace is drawn in the widget's background, which reaches its
    /// edges, and the clock in its content, which the system holds in by a
    /// margin as well as the widget's own padding. Fitted clear of the line
    /// alone, the trace ran under the clock on a Home Screen.
    @Test(
        "a recording's trace stops above its clock's line, whatever margin the system gives",
        arguments: [0.0, 11, 16, 22]
    )
    func traceStopsAboveTheClock(margin: Double) throws {
        let clock = TrailWidgetFooter(
            lead: .clock(start: Date(timeIntervalSince1970: 1_800_000_000)),
            isPaused: false,
            arrival: nil,
            metric: nil,
            spoken: []
        )
        let line = TrailWidgetFooterLine(footer: clock, onMap: false).frame(width: Self.width)
        let height = try #require(ImageRenderer(content: line).uiImage).size.height
        #expect(height > 10)
        for padding in [12.0, 14] {
            let reach = TrailWidgetEntryView.RecordingWidgetContent.clockLineReach(padding: padding, margin: margin)
            #expect(reach >= margin + padding + height, "padding \(padding)")
            // And by no more than a gap: the trace has little enough room.
            #expect(reach <= margin + padding + height + 8, "padding \(padding)")
        }
    }

    @Test("a line with its arrival left out still keeps to its width")
    func longLeadWithArrivalStaysInside() throws {
        let footer = TrailWidgetFooter(
            lead: .text("Залишилося 12 год 55 хв"),
            isPaused: false,
            arrival: TrailWidgetFooter.Arrival(words: "прибуття близько 16:40", time: "16:40"),
            metric: nil,
            spoken: []
        )
        let line = TrailWidgetFooterLine(footer: footer, onMap: true)
        #expect(try Self.drawnWidth(of: line, offered: Self.width) <= Self.width)
    }
}
