//
//  WalkSummaryPinTests.swift
//  OpenHikesTests
//
//  The map's pin while a walk's summary has it. Every screen that places a pin
//  shares the one, so a summary takes its own off as it goes, and never one
//  another screen has asked for since.
//

import CoreLocation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Walk summary pin")
struct WalkSummaryPinTests {
    private static let furthest = CLLocationCoordinate2D(latitude: 47.72, longitude: 12.87)
    private static let trailhead = CLLocationCoordinate2D(latitude: 47.70, longitude: 12.85)

    @Test("a summary takes the pin it placed with it")
    func aSummaryTakesItsPinWithIt() {
        let highlight = RouteHighlight()
        let pin = WalkSummaryPin()
        pin.move(highlight, to: Self.furthest)
        #expect(highlight.coordinate?.latitude == Self.furthest.latitude)

        pin.release(highlight)
        #expect(highlight.coordinate == nil)
    }

    @Test("a pin moved by a touch on the graph is still the summary's")
    func aScrubbedPinIsStillTheSummarys() {
        let highlight = RouteHighlight()
        let pin = WalkSummaryPin()
        pin.move(highlight, to: Self.furthest)
        pin.move(highlight, to: Self.trailhead)

        pin.release(highlight)
        #expect(highlight.coordinate == nil)
    }

    @Test("a pin another screen has placed since is left where it is")
    func anotherScreensPinIsLeft() {
        let highlight = RouteHighlight()
        let pin = WalkSummaryPin()
        pin.move(highlight, to: Self.furthest)
        // The hike's own screen, back on top, puts its pin at the trailhead.
        highlight.move(to: Self.trailhead)

        pin.release(highlight)
        #expect(highlight.coordinate?.latitude == Self.trailhead.latitude)
    }

    @Test("a pin another screen asked for where the summary's stood is that screen's")
    func aPinAskedForAgainWhereItStandsChangesHands() {
        let highlight = RouteHighlight()
        let pin = WalkSummaryPin()
        pin.move(highlight, to: Self.furthest)
        // The same place: nothing moves on the map, and the pin has a new
        // owner all the same.
        highlight.move(to: Self.furthest)

        pin.release(highlight)
        #expect(highlight.coordinate?.latitude == Self.furthest.latitude)
    }

    @Test("a summary that placed no pin takes none off")
    func aSummaryWithNoPinTakesNoneOff() {
        let highlight = RouteHighlight()
        highlight.move(to: Self.trailhead)

        WalkSummaryPin().release(highlight)
        #expect(highlight.coordinate?.latitude == Self.trailhead.latitude)
    }

    @Test("a pin is given up once: the next screen's is not taken by a second leaving")
    func aPinIsGivenUpOnce() {
        let highlight = RouteHighlight()
        let pin = WalkSummaryPin()
        pin.move(highlight, to: Self.furthest)
        pin.release(highlight)
        highlight.move(to: Self.trailhead)

        pin.release(highlight)
        #expect(highlight.coordinate?.latitude == Self.trailhead.latitude)
    }
}
