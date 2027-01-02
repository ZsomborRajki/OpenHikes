//
//  TrailStatsPresentationTests.swift
//  OpenWidgetTests
//
//  What the Trail Stats widget says for each of its three subjects: a walk
//  under way, a trail nobody is on, and a recording. The widget draws these
//  words and nothing else, so reading them here is reading the widget.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Trail stats presentation")
struct TrailStatsPresentationTests {
    /// Metric, so the figures below are the ones the fixtures are written in.
    private static let locale = Locale(identifier: "de_DE")
    private static let written = Date(timeIntervalSince1970: 1_750_000_000)

    private static func walk(
        state: SharedTrailSnapshot.Walk.State = .active,
        secondsLeft: TimeInterval? = 5400,
        ascentLeft: Double? = 410
    ) -> SharedTrailSnapshot.Walk {
        SharedTrailSnapshot.Walk(
            state: state,
            coveredFraction: 0.4,
            activeSeconds: 3600,
            secondsLeft: secondsLeft,
            metersLeft: 6000,
            ascentLeftMeters: ascentLeft
        )
    }

    private static func trail(
        heights: Bool = true,
        fix: Bool = false,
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
            elevationProfileMeters: heights ? [600, 1014, 700] : nil,
            liveFix: fix ? .init(
                coordinate: .init(latitude: 47.635, longitude: 12.865),
                distanceAlongRouteMeters: 2500,
                offRouteMeters: 5,
                timestamp: written,
                elevationMeters: heights ? 742 : nil
            ) : nil,
            walk: walk,
            updatedAt: written
        )
    }

    private static func presentation(
        _ snapshot: SharedTrailSnapshot,
        now: Date = written
    ) -> TrailStatsPresentation {
        TrailStatsPresentation(trail: snapshot, now: now, locale: locale)
    }

    private static func length(_ meters: Double) -> String {
        WidgetFormat.length(meters: meters, locale: locale)
    }

    private static func height(_ meters: Double) -> String {
        WidgetFormat.elevation(meters: meters, locale: locale)
    }

    private static func spokenLength(_ meters: Double) -> String {
        WidgetFormat.length(meters: meters, locale: locale, width: .wide)
    }

    private static func spokenHeight(_ meters: Double) -> String {
        WidgetFormat.elevation(meters: meters, locale: locale, width: .wide)
    }

    private static func clockTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }

    // MARK: A walk under way

    @Test("a walk leads with its time left, then the distance and the arrival")
    func walkLeadsWithTimeLeft() {
        let presentation = Self.presentation(Self.trail(fix: true, walk: Self.walk()))

        #expect(presentation.title == "Ridge Loop")
        #expect(presentation.stateGlyph == nil)
        #expect(presentation.heading == .text("\(WidgetFormat.timeLeft(seconds: 5400)) left"))
        let arrival = Self.clockTime(Self.written.addingTimeInterval(5400))
        #expect(presentation.detail == "\(Self.length(6000)) · arrive about \(arrival)")
        #expect(presentation.chips.isEmpty)
        #expect(presentation.progress?.fraction == 0.4)
        #expect(presentation.progress?.percent == WidgetFormat.percent(0.4, locale: Self.locale))
        #expect(presentation.lines.map(\.text) == [
            "\(Self.height(410)) still to climb",
            "\(Self.height(742)) now · top \(Self.height(1014))",
        ])
        #expect(presentation.profile?.position == 0.25)
    }

    /// The widget is redrawn far less often than the walk moves. A clock
    /// time that has passed is a time the hiker missed, and the time left
    /// that gave it has run out with it.
    @Test("once its arrival has come, a walk under way leads with the distance left")
    func pastArrivalIsDropped() {
        let late = Self.written.addingTimeInterval(5401)
        let presentation = Self.presentation(Self.trail(fix: true, walk: Self.walk()), now: late)
        #expect(presentation.heading == .text("\(Self.length(6000)) left"))
        #expect(presentation.detail == "\(Self.length(10_000)) long")
    }

    @Test("a paused walk keeps its time left however late it is drawn")
    func pausedWalkKeepsItsEstimate() {
        let late = Self.written.addingTimeInterval(86_400)
        let presentation = Self.presentation(Self.trail(fix: true, walk: Self.walk(state: .paused)), now: late)
        #expect(presentation.heading == .text("\(WidgetFormat.timeLeft(seconds: 5400)) left"))
    }

    @Test("a walk with no estimate leads with the distance left")
    func noEstimateLeadsWithDistance() {
        let presentation = Self.presentation(Self.trail(fix: true, walk: Self.walk(secondsLeft: nil)))
        #expect(presentation.heading == .text("\(Self.length(6000)) left"))
        #expect(presentation.detail == "\(Self.length(10_000)) long")
    }

    @Test("a paused walk says so with a glyph, and promises no arrival")
    func pausedWalk() {
        let presentation = Self.presentation(Self.trail(fix: true, walk: Self.walk(state: .paused)))
        #expect(presentation.stateGlyph == .paused)
        #expect(presentation.detail == Self.length(6000))
        #expect(presentation.spokenValue(showing: .lines, weather: nil).words.hasPrefix("Paused, "))
    }

    /// The route's whole climb in this place would read as what is left: on
    /// the way down from a 600 m climb it would say there were 600 m to go.
    @Test("a walk with nothing left to climb says nothing about a climb")
    func nothingLeftToClimb() {
        let presentation = Self.presentation(Self.trail(fix: true, walk: Self.walk(ascentLeft: 0)))
        #expect(presentation.lines.map(\.text) == ["\(Self.height(742)) now · top \(Self.height(1014))"])
        #expect(!presentation.spokenValue(showing: .lines, weather: nil).words.contains("Ascent"))
        // A walk that could not measure the way ahead still states the
        // route's climb, as a plain follow does.
        let unmeasured = Self.presentation(Self.trail(fix: true, walk: Self.walk(ascentLeft: nil)))
        #expect(unmeasured.lines.first?.text == "Ascent \(Self.height(620))")
    }

    /// A position with no walk has no pace and no way ahead to measure: the
    /// distance leads, and the climb is the route's own.
    @Test("a plain follow leads with the distance left, and states the route's climb")
    func plainFollow() {
        let presentation = Self.presentation(Self.trail(fix: true))
        #expect(presentation.heading == .text("\(Self.length(7500)) left"))
        #expect(presentation.detail == "\(Self.length(10_000)) long")
        #expect(presentation.progress?.fraction == 0.25)
        #expect(presentation.lines.map(\.text) == [
            "Ascent \(Self.height(620))",
            "\(Self.height(742)) now · top \(Self.height(1014))",
        ])
        #expect(presentation.spokenValue(showing: .lines, weather: nil).words.contains("25 percent complete"))
    }

    // MARK: A trail nobody is on

    @Test("a trail nobody is on leads with its length, climb and descent")
    func idleTrail() {
        let presentation = Self.presentation(Self.trail())
        #expect(presentation.heading == .text(Self.length(10_000)))
        #expect(presentation.detail == nil)
        #expect(presentation.chips.map(\.kind) == [.ascent, .descent])
        #expect(presentation.progress == nil)
        #expect(presentation.lines.map(\.text) == ["Lowest \(Self.height(600)) · top \(Self.height(1014))"])
        #expect(presentation.grid.map(\.kind) == [.highPoint, .lowPoint])
        #expect(presentation.profile?.position == nil)
    }

    @Test("a trail with no heights is its length and nothing made up")
    func idleTrailWithoutHeights() {
        let presentation = Self.presentation(Self.trail(heights: false))
        #expect(presentation.heading == .text(Self.length(10_000)))
        #expect(presentation.chips.isEmpty)
        #expect(presentation.lines.isEmpty)
        #expect(presentation.grid.isEmpty)
        #expect(presentation.profile == nil)
        #expect(presentation.spokenValue(showing: .grid, weather: nil).words == "\(Self.spokenLength(10_000)) long")
    }

    // MARK: A recording

    private static func recording(
        capturing: Bool = true,
        elapsed: TimeInterval = 1740,
        updatedAt: Date = written
    ) -> SharedRecordingSnapshot {
        SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: written.addingTimeInterval(-2000),
            distanceMeters: 2420,
            pointCount: 312,
            polyline: [],
            elevationGainMeters: 180,
            averageSpeedMetersPerSecond: 1.4,
            elapsedSeconds: elapsed,
            isCapturingFixes: capturing,
            updatedAt: updatedAt
        )
    }

    /// The clock is the recorder's own figure at the moment of the write,
    /// ticked on by the system: not the time since the session began.
    @Test("a running recording ticks the recorder's clock")
    func runningRecording() {
        let presentation = TrailStatsPresentation(recording: Self.recording(), locale: Self.locale)
        #expect(presentation.stateGlyph == .recording)
        #expect(presentation.heading == .clock(start: Self.written.addingTimeInterval(-1740)))
        let speed = WidgetFormat.speed(metersPerSecond: 1.4, locale: Self.locale)
        #expect(presentation.detail == "\(Self.length(2420)) · \(speed)")
        #expect(presentation.progress == nil)
        #expect(presentation.lines.map(\.text) == ["\(Self.height(180)) climbed"])
        #expect(presentation.grid.map(\.kind) == [.distance, .averageSpeed, .ascent, .points])
        #expect(presentation.profile == nil)
    }

    /// The large size draws the grid in place of the line under the clock,
    /// so the distance and the speed are said once whichever size speaks.
    @Test("a recording says its distance and speed once, in either size")
    func recordingSpeechSaysEachFigureOnce() {
        let presentation = TrailStatsPresentation(recording: Self.recording(), locale: Self.locale)
        #expect(presentation.gridRepeatsDetail)
        let hiked = "Hiked \(Self.spokenLength(2420))"
        for detail in [TrailStatsPresentation.Detail.grid, .lines] {
            let spoken = presentation.spokenValue(showing: detail, weather: nil).words
            #expect(spoken.components(separatedBy: hiked).count == 2, "\(detail)")
            #expect(spoken.hasPrefix("Elapsed "), "\(detail)")
        }
        #expect(presentation.spokenValue(showing: .grid, weather: nil).words.contains("Track points"))
        #expect(presentation.spokenValue(showing: .lines, weather: nil).words.contains("climbed"))
    }

    /// The heading ticks on between two redraws, and what VoiceOver hears
    /// in its place is the same clock.
    @Test("a recording's clock leads what is spoken, and goes on counting there")
    func recordingClockIsSpokenLive() throws {
        let recording = Self.recording(capturing: false)
        let presentation = TrailStatsPresentation(recording: recording, locale: Self.locale)
        for detail in [TrailStatsPresentation.Detail.lines, .grid] {
            let live = try #require(presentation.spokenValue(showing: detail, weather: nil).live, "\(detail)")
            #expect(live.lead == "Elapsed ", "\(detail)")
            #expect(live.start == recording.clockStart, "\(detail)")
            #expect(live.rest.hasPrefix(", "), "\(detail)")
        }
        // A trail's heading is words.
        let trail = TrailStatsPresentation(trail: Self.trail(), now: Self.written, locale: Self.locale)
        #expect(trail.spokenValue(showing: .lines, weather: nil).live == nil)
    }

    /// The clock is the session's, which a pause does not stop: it is the
    /// one the app's recording bar ticks. The glyph says the pause.
    @Test("a paused recording keeps the session's clock running, under a pause glyph")
    func pausedRecording() {
        let presentation = TrailStatsPresentation(recording: Self.recording(capturing: false), locale: Self.locale)
        #expect(presentation.stateGlyph == .paused)
        #expect(presentation.heading == .clock(start: Self.written.addingTimeInterval(-1740)))
    }

    /// The app publishes again while paused, on a scene change, with the
    /// session's clock five minutes on. A heading that stood still at the
    /// pause would jump by those five minutes with nothing resumed.
    @Test("a paused recording published again later shows the same clock")
    func pausedRecordingPublishedAgain() {
        let atPause = TrailStatsPresentation(
            recording: Self.recording(capturing: false, elapsed: 600),
            locale: Self.locale
        )
        let later = TrailStatsPresentation(
            recording: Self.recording(
                capturing: false,
                elapsed: 900,
                updatedAt: Self.written.addingTimeInterval(300)
            ),
            locale: Self.locale
        )
        #expect(atPause.heading == later.heading)
        #expect(later.heading == .clock(start: Self.written.addingTimeInterval(-600)))
    }

    // MARK: Speech

    /// The two sizes draw different figures under the heading, and each
    /// speaks its own: both would say the heights twice.
    @Test("each size speaks the figures it draws, and the temperature last")
    func speechFollowsTheSize() throws {
        let presentation = Self.presentation(Self.trail(fix: true, walk: Self.walk()))
        #expect(!presentation.gridRepeatsDetail)
        let weather = try #require(
            SharedWeatherReading(temperatureCelsius: 14, capturedAt: Self.written, subject: .hiker)
        )

        let lines = presentation.spokenValue(showing: .lines, weather: weather).words
        #expect(lines.contains("still to climb"))
        #expect(!lines.contains("Highest point"))
        #expect(lines.contains("40 percent hiked"))
        #expect(lines.hasSuffix(weather.spoken()))

        let grid = presentation.spokenValue(showing: .grid, weather: nil).words
        #expect(grid.contains("Climb left \(Self.spokenHeight(410))"))
        #expect(grid.contains("Highest point \(Self.spokenHeight(1014))"))
        #expect(!grid.contains("still to climb"))
    }

    @Test("a time left and a time walked are spoken with their units in words")
    func timesAreSpokenInWords() {
        let ahead = Self.presentation(Self.trail(fix: true, walk: Self.walk()))
        let left = "\(WidgetFormat.timeLeft(seconds: 5400, width: .wide)) left"
        #expect(ahead.heading != .text(left))
        #expect(ahead.spokenValue(showing: .lines, weather: nil).words.hasPrefix(left))

        let elapsed = ahead.grid.first { $0.kind == .elapsed }
        let walked = Self.walk().activeSeconds
        #expect(elapsed?.value == WidgetFormat.elapsed(seconds: walked))
        #expect(elapsed?.spokenValue == WidgetFormat.elapsed(seconds: walked, width: .wide))
    }

    /// VoiceOver reads "km", "ft" and "km/h" as letters. What is drawn keeps
    /// them.
    @Test("lengths, heights and speeds are spoken with their units in words", arguments: [
        ("de_DE", ["7,5 Kilometer left", "10 Kilometer long", "742 Meter now", "5,0 Kilometer pro Stunde"]),
        ("en_US", ["4.7 miles left", "6.2 miles long", "2,434 feet now", "3.1 miles per hour"]),
    ])
    func figuresAreSpokenInWords(identifier: String, expected: [String]) {
        let region = Locale(identifier: identifier)
        let trail = TrailStatsPresentation(trail: Self.trail(fix: true), now: Self.written, locale: region)
        let recording = TrailStatsPresentation(recording: Self.recording(), locale: region)
        let spoken = [trail, recording]
            .map { $0.spokenValue(showing: .lines, weather: nil).words }
            .joined(separator: ", ")
        for figure in expected {
            #expect(spoken.contains(figure), "\(figure) in \(spoken)")
        }
    }
}
