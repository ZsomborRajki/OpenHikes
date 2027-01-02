//
//  TrailStatsFiguresTests.swift
//  OpenHikesSharedTests
//
//  The Trail Stats widget's grid and its arrival time: which figures a
//  payload offers, in what order, and which it leaves out. A rendered widget
//  cannot be asked any of that from a test, which is why the choosing is in
//  this package and not in the view.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Trail stats figures")
struct TrailStatsFiguresTests {
    /// Metric, so the figures below are the ones the fixtures are written in.
    private static let locale = Locale(identifier: "de_DE")
    private static let written = Date(timeIntervalSince1970: 1_700_000_000)

    private static func walk(
        state: SharedTrailSnapshot.Walk.State = .active,
        covered: Double = 0.4,
        activeSeconds: TimeInterval = 3600,
        secondsLeft: TimeInterval? = 5400,
        ascentLeft: Double? = 410
    ) -> SharedTrailSnapshot.Walk {
        SharedTrailSnapshot.Walk(
            state: state,
            coveredFraction: covered,
            activeSeconds: activeSeconds,
            secondsLeft: secondsLeft,
            metersLeft: 6000,
            ascentLeftMeters: ascentLeft
        )
    }

    private static func snapshot(
        heights: Bool = true,
        liveElevation: Double? = nil,
        walk: SharedTrailSnapshot.Walk? = nil
    ) -> SharedTrailSnapshot {
        SharedTrailSnapshot(
            hikeID: UUID(),
            title: "Ridge Loop",
            tintHex: "#34C759FF",
            totalDistanceMeters: 10_000,
            polyline: [
                .init(latitude: 47.63, longitude: 12.86),
                .init(latitude: 47.64, longitude: 12.87),
            ],
            elevationLowMeters: heights ? 600 : nil,
            elevationHighMeters: heights ? 1014 : nil,
            elevationGainMeters: heights ? 620 : nil,
            elevationLossMeters: heights ? 580 : nil,
            liveFix: liveElevation.map { elevation in
                .init(
                    coordinate: .init(latitude: 47.635, longitude: 12.865),
                    distanceAlongRouteMeters: 4000,
                    offRouteMeters: 5,
                    timestamp: written,
                    elevationMeters: elevation
                )
            },
            walk: walk,
            updatedAt: written
        )
    }

    // MARK: Nobody on the trail

    /// The heading above the grid is the trail's length, climb and descent,
    /// so the grid is what those leave out.
    @Test("a trail nobody is on offers the two heights it runs between")
    func idleTrailOffersItsHeights() {
        let grid = Self.snapshot().statsGrid(locale: Self.locale)
        #expect(grid.map(\.kind) == [.highPoint, .lowPoint])
        #expect(grid.map(\.value) == [
            WidgetFormat.elevation(meters: 1014, locale: Self.locale),
            WidgetFormat.elevation(meters: 600, locale: Self.locale),
        ])
    }

    /// VoiceOver reads "m" and "ft" as letters.
    @Test("the two heights are spoken in words, in the region's unit", arguments: [
        ("de_DE", ["1.014 Meter", "600 Meter"]),
        ("en_US", ["3,327 feet", "1,969 feet"]),
    ])
    func heightsAreSpokenInWords(identifier: String, expected: [String]) {
        let grid = Self.snapshot().statsGrid(locale: Locale(identifier: identifier))
        #expect(grid.map(\.spokenValue) == expected)
    }

    @Test("a trail with no heights offers no figures, and no dashes")
    func idleTrailWithoutHeightsOffersNothing() {
        #expect(Self.snapshot(heights: false).statsGrid(locale: Self.locale).isEmpty)
        #expect(!Self.snapshot().isUnderWay)
    }

    // MARK: Under way

    @Test("a walk leads with what is ahead, then what is behind")
    func walkOffersSixFigures() {
        let grid = Self.snapshot(liveElevation: 742, walk: Self.walk()).statsGrid(locale: Self.locale)
        #expect(grid.map(\.kind) == [.ascentLeft, .currentElevation, .highPoint, .elapsed, .distance, .length])
        #expect(grid.first?.value == WidgetFormat.elevation(meters: 410, locale: Self.locale))
        // Four tenths of ten kilometres.
        #expect(
            grid.first { $0.kind == .distance }?.value == WidgetFormat.length(meters: 4000, locale: Self.locale)
        )
    }

    @Test("a walk's lengths and heights are spoken in words")
    func walkIsSpokenInWords() {
        let grid = Self.snapshot(liveElevation: 742, walk: Self.walk()).statsGrid(locale: Self.locale)
        let spoken = Dictionary(uniqueKeysWithValues: grid.map { ($0.kind, $0.spokenValue) })
        #expect(spoken[.ascentLeft] == "410 Meter")
        #expect(spoken[.currentElevation] == "742 Meter")
        #expect(spoken[.distance] == "4 Kilometer")
        #expect(spoken[.length] == "10 Kilometer")
    }

    /// A position with no walk has no climb ahead, no clock and no coverage,
    /// so the route's own climb and descent take the places those leave.
    @Test("a plain follow fills the grid from the route's own figures")
    func plainFollowFallsBackToTheRoute() {
        let snapshot = Self.snapshot(liveElevation: 742)
        #expect(snapshot.isUnderWay)
        #expect(
            snapshot.statsGrid(locale: Self.locale).map(\.kind)
                == [.currentElevation, .highPoint, .length, .ascent, .descent]
        )
    }

    @Test("the time walked is in hours and minutes, and a minute not finished is not credited")
    func timeWalkedIsRoundedDown() throws {
        let grid = Self.snapshot(liveElevation: 742, walk: Self.walk(activeSeconds: 7979))
            .statsGrid(locale: Self.locale)
        let elapsed = try #require(grid.first { $0.kind == .elapsed })
        #expect(elapsed.value == Duration.seconds(7920).formatted(
            Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .abbreviated)
        ))
    }

    @Test("a walk's first minute states no time spent")
    func firstMinuteHasNoElapsed() {
        let grid = Self.snapshot(liveElevation: 742, walk: Self.walk(activeSeconds: 59)).statsGrid(locale: Self.locale)
        #expect(!grid.contains { $0.kind == .elapsed })
    }

    @Test("nothing left to climb is left out", arguments: [nil, 0, 0.4, -12, Double.nan])
    func noClimbAheadIsOmitted(ascentLeft: Double?) {
        let grid = Self.snapshot(liveElevation: 742, walk: Self.walk(ascentLeft: ascentLeft))
            .statsGrid(locale: Self.locale)
        #expect(!grid.contains { $0.kind == .ascentLeft })
    }

    @Test("coverage is a share of the route's length, and never more than all of it")
    func coveredMeters() {
        #expect(Self.snapshot(walk: Self.walk(covered: 0.4)).coveredMeters == 4000)
        #expect(Self.snapshot(walk: Self.walk(covered: 1.3)).coveredMeters == 10_000)
        #expect(Self.snapshot(liveElevation: 742).coveredMeters == nil)
    }

    // MARK: Arrival

    @Test("an active walk arrives its time left after the payload was written")
    func arrivalIsWrittenPlusTimeLeft() {
        let snapshot = Self.snapshot(walk: Self.walk(secondsLeft: 5400))
        #expect(snapshot.arrival == Self.written.addingTimeInterval(5400))
    }

    @Test("a walk that is not moving toward its end has no arrival", arguments: [
        SharedTrailSnapshot.Walk.State.paused, .finished,
    ])
    func stoppedWalkHasNoArrival(state: SharedTrailSnapshot.Walk.State) {
        #expect(Self.snapshot(walk: Self.walk(state: state)).arrival == nil)
    }

    @Test("no estimate is no arrival", arguments: [nil, 0, -60, Double.infinity, Double.nan])
    func noEstimateIsNoArrival(secondsLeft: Double?) {
        #expect(Self.snapshot(walk: Self.walk(secondsLeft: secondsLeft)).arrival == nil)
        #expect(Self.snapshot(liveElevation: 742).arrival == nil)
    }

    // MARK: Time left

    @Test("a walk under way keeps its time left until its arrival, and gives it up from then")
    func timeLeftGoesWithItsArrival() {
        let snapshot = Self.snapshot(walk: Self.walk(secondsLeft: 5400))
        #expect(snapshot.secondsLeft(asOf: Self.written) == 5400)
        #expect(snapshot.secondsLeft(asOf: Self.written.addingTimeInterval(5399)) == 5400)
        #expect(snapshot.secondsLeft(asOf: Self.written.addingTimeInterval(5400)) == nil)
        #expect(snapshot.secondsLeft(asOf: Self.written.addingTimeInterval(86_400)) == nil)
    }

    @Test("a paused walk's time left stands still with it, however late it is asked")
    func pausedTimeLeftStands() {
        let snapshot = Self.snapshot(walk: Self.walk(state: .paused, secondsLeft: 5400))
        #expect(snapshot.secondsLeft(asOf: Self.written.addingTimeInterval(86_400)) == 5400)
    }

    @Test("no walk, and a walk with no estimate, have no time left")
    func noEstimateIsNoTimeLeft() {
        #expect(Self.snapshot(liveElevation: 742).secondsLeft(asOf: Self.written) == nil)
        #expect(Self.snapshot(walk: Self.walk(secondsLeft: nil)).secondsLeft(asOf: Self.written) == nil)
    }

    // MARK: A recording

    @Test("a recording's grid is everything it measures but its clock")
    func recordingGrid() {
        let recording = SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: Self.written,
            distanceMeters: 2420,
            pointCount: 312,
            polyline: [],
            elevationGainMeters: 180,
            averageSpeedMetersPerSecond: 1.4
        )
        #expect(
            recording.statsGrid(locale: Self.locale).map(\.kind) == [.distance, .averageSpeed, .ascent, .points]
        )
        #expect(
            recording.statsGrid(locale: Self.locale).map(\.spokenValue)
                == ["2,4 Kilometer", "5,0 Kilometer pro Stunde", "180 Meter", "312"]
        )

        let fresh = SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: Self.written,
            distanceMeters: 0,
            pointCount: 0,
            polyline: []
        )
        #expect(fresh.statsGrid(locale: Self.locale).isEmpty)
    }
}
