//
//  TrailStopLineTests.swift
//  OpenHikesTests
//
//  What a stop says in words: its heading and the line under it, on its row,
//  its card and its pin.
//
//  Every figure is compared with what the app's own formatters print, never
//  with a literal: the simulator CI runs on measures in feet, and this
//  machine's in metres.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Trail stop line")
struct TrailStopLineTests {
    private static func stop(named name: String = "", height: Double? = nil) -> TrailWaypoint {
        TrailWaypoint(latitude: 47.63, longitude: 12.86, name: name, heightMeters: height)
    }

    private static func elevation(_ meters: Double) -> String {
        HikeFormat.elevation(Measurement(value: meters, unit: UnitLength.meters))
    }

    private static func length(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }

    // MARK: - The heading

    @Test("a named stop is headed by its name, whatever it is to the route")
    func aNameLeads() {
        let named = Self.stop(named: "Kühroint", height: 1420)
        #expect(TrailStopLine.heading(of: named, as: .start) == "Kühroint")
        #expect(TrailStopLine.heading(of: named, as: .stop(number: 2)) == "Kühroint")
    }

    /// The fourth place a name is looked for is none, and the row reads the
    /// stop's height instead — which tells it from the stop before it where
    /// "Stop 3" beside "Stop 2" did not.
    @Test("a stop along the way that nothing named reads its height")
    func anUnnamedStopReadsItsHeight() {
        let heading = TrailStopLine.heading(of: Self.stop(height: 1420), as: .stop(number: 3))
        #expect(heading == "Point at \(Self.elevation(1420))")
    }

    @Test("an unnamed stop of unknown height is called by its pin's number")
    func anUnmeasuredStopIsNumbered() {
        #expect(TrailStopLine.heading(of: Self.stop(), as: .stop(number: 3)) == "Stop 3")
    }

    /// *Start* says more than a height does, so an end keeps its word and
    /// carries the height underneath.
    @Test("an unnamed end keeps its word, and its height goes underneath", arguments: [TrailStopRole.start, .end])
    func anEndKeepsItsWord(_ role: TrailStopRole) {
        let measured = Self.stop(height: 110)
        #expect(TrailStopLine.heading(of: measured, as: role) == role.title)
        #expect(TrailStopLine.detail(of: measured, as: role, along: 0) == Self.elevation(110))
    }

    // MARK: - The line under it

    /// The number is the dot's, at the head of the row, so the words under a
    /// name are what differs from one stop to the next.
    @Test("a row's line is height and distance, and leaves the number to its dot")
    func aRowSaysHeightAndDistance() {
        let stop = Self.stop(named: "Kühroint", height: 1420)
        let line = TrailStopLine.detail(of: stop, as: .stop(number: 2), along: 5400)
        #expect(line == "\(Self.elevation(1420)) · \(Self.length(5400))")
    }

    @Test("an end says so under its name")
    func anEndIsSaidUnderAName() {
        let start = Self.stop(named: "Schönau am Königssee")
        #expect(TrailStopLine.detail(of: start, as: .start, along: 0) == "Start")
        let end = Self.stop(named: "St. Bartholomä", height: 604)
        #expect(
            TrailStopLine.detail(of: end, as: .end, along: 10_000)
                == "Destination · \(Self.elevation(604)) · \(Self.length(10_000))"
        )
    }

    @Test("a height that is the heading is not said again underneath")
    func theHeightIsSaidOnce() {
        let line = TrailStopLine.detail(of: Self.stop(height: 1420), as: .stop(number: 3), along: 2100)
        #expect(line == Self.length(2100))
    }

    /// The start, with nothing known about it: its heading says everything
    /// there is, and "0 m" would be a line spent on nothing.
    @Test("nothing is said where there is nothing to add")
    func nothingToAdd() {
        #expect(TrailStopLine.detail(of: Self.stop(), as: .start, along: 0) == nil)
        #expect(TrailStopLine.spokenDetail(of: Self.stop(), as: .start, along: 0).isEmpty)
    }

    /// The route this line was first added for: MapKit called two pins in one
    /// forest by their postcode, and nothing else on either row said which of
    /// the pins it was.
    @Test("two stops with the same name are still told apart")
    func sameNamesAreToldApart() {
        let lower = Self.stop(named: "4810 Gmunden", height: 640)
        let higher = Self.stop(named: "4810 Gmunden", height: 702)
        let first = TrailStopLine.detail(of: lower, as: .stop(number: 2), along: 900)
        let second = TrailStopLine.detail(of: higher, as: .stop(number: 3), along: 2100)
        #expect(first != second)
    }

    // MARK: - Where there is no numbered dot

    @Test("a card says the number its row's dot carries")
    func aCardSaysTheNumber() throws {
        let line = try #require(
            TrailStopLine.detail(
                of: Self.stop(named: "Kühroint", height: 1420),
                as: .stop(number: 2),
                along: 5400,
                saysStopNumber: true
            )
        )
        #expect(line.hasPrefix("Stop 2 · "))
    }

    /// VoiceOver does not read the digit inside a dot, so the role is said
    /// whenever the heading is not it — and not twice when it is.
    @Test("VoiceOver hears the role a heading hides")
    func theSpokenLineSaysTheRole() {
        let named = TrailStopLine.spokenDetail(of: Self.stop(named: "Kühroint"), as: .stop(number: 2), along: 5400)
        #expect(named.hasPrefix("Stop 2"))
        let measured = TrailStopLine.spokenDetail(of: Self.stop(height: 1420), as: .stop(number: 3), along: 2100)
        #expect(measured.hasPrefix("Stop 3"), "a heading made of a height hides the role too")
        let numbered = TrailStopLine.spokenDetail(of: Self.stop(), as: .stop(number: 3), along: 2100)
        #expect(!numbered.contains("Stop 3"), "the heading has already said it")
    }

    /// The card a tap on a stop's pin opens is headed like its row.
    @Test("a stop's card is headed like its row")
    func theCardAgreesWithTheRow() throws {
        let draft = TrailDraft()
        for latitude in [47.6300, 47.6320, 47.6340] {
            draft.append(CLLocationCoordinate2D(latitude: latitude, longitude: 12.86))
        }
        draft.describe(waypointWith: draft.waypoints[1].id, as: "Gellért-hegy")
        draft.describe(waypointWith: draft.waypoints[1].id, heightMeters: 235)

        for (index, waypoint) in draft.waypoints.enumerated() {
            let role = draft.role(ofWaypointAt: index)
            let card = try #require(TrailPlaceCard(.stop(waypoint.id), in: draft, droppedPin: nil))
            #expect(card.title == TrailStopLine.heading(of: waypoint, as: role))
            #expect(
                card.subtitle == TrailStopLine.detail(
                    of: waypoint,
                    as: role,
                    along: draft.distanceAlongLine(toWaypointAt: index),
                    saysStopNumber: true
                )
            )
        }
    }
}
