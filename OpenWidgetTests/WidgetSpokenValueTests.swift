//
//  WidgetSpokenValueTests.swift
//  OpenWidgetTests
//
//  What a widget's one accessibility element says after its name: the parts
//  in order, and a recording's clock among them cut out to be counted on.
//  That the system counts it on is not something a hosted suite can see: it
//  was read off a widget on a Home Screen (`WidgetSpokenValue`).
//

import Foundation
import Testing

@Suite("Widget spoken value")
struct WidgetSpokenValueTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private static let clock = WidgetSpokenValue.Part.clock(label: "Elapsed", start: start, written: "29:00")

    @Test("the parts are said in order with a comma between, and nothing empty or missing is said")
    func wordsInOrder() {
        let spoken = WidgetSpokenValue([.words("Paused"), nil, .words(""), .words("6 km left")])
        #expect(spoken.words == "Paused, 6 km left")
        #expect(spoken.parts == [.words("Paused"), .words("6 km left")])
        #expect(spoken.live == nil)
        #expect(WidgetSpokenValue([nil, .words("")]).words.isEmpty)
    }

    @Test("as words, a clock is what it read when the payload was written")
    func clockAsWritten() {
        let spoken = WidgetSpokenValue([.words("300 pts"), Self.clock, .words("Hiked 2.2 km")])
        #expect(spoken.words == "300 pts, Elapsed 29:00, Hiked 2.2 km")
    }

    @Test("a clock is cut out with the word for what it counts before it, and the rest after")
    func clockBetweenWords() throws {
        let live = try #require(
            WidgetSpokenValue([.words("300 pts"), Self.clock, .words("Hiked 2.2 km"), .words("12°")]).live
        )
        #expect(live.lead == "300 pts, Elapsed ")
        #expect(live.start == Self.start)
        #expect(live.rest == ", Hiked 2.2 km, 12°")
    }

    @Test("a clock that leads, or stands alone, has no comma before it or after it")
    func clockAtTheEnds() throws {
        let leading = try #require(WidgetSpokenValue([Self.clock, .words("Hiked 2.2 km")]).live)
        #expect(leading == WidgetSpokenValue.Live(lead: "Elapsed ", start: Self.start, rest: ", Hiked 2.2 km"))

        let alone = try #require(WidgetSpokenValue([Self.clock]).live)
        #expect(alone == WidgetSpokenValue.Live(lead: "Elapsed ", start: Self.start, rest: ""))
    }

    @Test("one clock is counted on: a second is said as it was written")
    func oneClock() throws {
        let later = WidgetSpokenValue.Part.clock(label: "Moving", start: Self.start, written: "20:00")
        let live = try #require(WidgetSpokenValue([Self.clock, later]).live)
        #expect(live.lead == "Elapsed ")
        #expect(live.rest == ", Moving 20:00")
    }
}
