//
//  TrailWidgetFooterTests.swift
//  OpenWidgetTests
//
//  What the Trail widget's bottom line says, and when it says nothing. The
//  line exists only while something is happening, so the first thing held
//  here is that a trail nobody is on has none: the widget is a map, and an
//  idle one keeps its lower edge.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Trail widget footer")
struct TrailWidgetFooterTests {
    /// Metric, so the figures below are the ones the fixtures are written in.
    private static let locale = Locale(identifier: "de_DE")
    private static let written = Date(timeIntervalSince1970: 1_750_000_000)

    private static func walk(
        state: SharedTrailSnapshot.Walk.State = .active,
        secondsLeft: TimeInterval? = 5400
    ) -> SharedTrailSnapshot.Walk {
        SharedTrailSnapshot.Walk(
            state: state,
            coveredFraction: 0.4,
            furthestDistanceMeters: 4000,
            activeSeconds: 3600,
            startedAt: written.addingTimeInterval(-3600),
            secondsLeft: secondsLeft,
            metersLeft: 6000
        )
    }

    private static func trail(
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
            elevationGainMeters: 620,
            liveFix: fix ? .init(
                coordinate: .init(latitude: 47.635, longitude: 12.865),
                distanceAlongRouteMeters: 2500,
                offRouteMeters: 5,
                timestamp: written
            ) : nil,
            walk: walk,
            updatedAt: written
        )
    }

    private static func recording(speed: Double? = 1.2) -> SharedRecordingSnapshot {
        SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: written.addingTimeInterval(-1800),
            distanceMeters: 2160,
            pointCount: 300,
            polyline: [
                .init(latitude: 47.63, longitude: 12.86),
                .init(latitude: 47.64, longitude: 12.87),
            ],
            elevationGainMeters: 140,
            averageSpeedMetersPerSecond: speed,
            elapsedSeconds: 1740,
            updatedAt: written
        )
    }

    private static func footer(_ snapshot: SharedTrailSnapshot, now: Date = written) -> TrailWidgetFooter? {
        TrailWidgetFooter(trail: snapshot, now: now, locale: locale)
    }

    private static func clockTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }

    // MARK: A trail

    @Test("a trail nobody is on has no bottom line")
    func idleTrailHasNone() {
        #expect(Self.footer(Self.trail()) == nil)
    }

    @Test("a walk says its time left, and when it arrives in both lengths")
    func walkSaysTimeLeftAndArrival() throws {
        let footer = try #require(Self.footer(Self.trail(fix: true, walk: Self.walk())))
        let left = "\(WidgetFormat.timeLeft(seconds: 5400)) left"
        let arrival = Self.clockTime(Self.written.addingTimeInterval(5400))

        #expect(footer.lead == .text(left))
        #expect(!footer.isPaused)
        #expect(footer.arrival == TrailWidgetFooter.Arrival(words: "arrive about \(arrival)", time: arrival))
        #expect(footer.metric == nil)
        #expect(footer.spoken == [.words(left), .words("arrive about \(arrival)")])
    }

    /// The widget is redrawn far less often than the walk moves. A clock
    /// time that has passed is a time the hiker missed, and the time left
    /// that gave it has run out: the same payload said "1 hr, 30 min left"
    /// for hours after the hiker was due.
    @Test("once its arrival has come, a walk under way says the distance left and no time", arguments: [5400, 5401])
    func pastArrivalIsLeftOut(secondsOn: TimeInterval) throws {
        let snapshot = Self.trail(fix: true, walk: Self.walk())
        let footer = try #require(Self.footer(snapshot, now: Self.written.addingTimeInterval(secondsOn)))
        #expect(footer.arrival == nil)
        #expect(footer.lead == .text("\(WidgetFormat.length(meters: 6000, locale: Self.locale)) left"))
        #expect(footer.spoken.isEmpty, "the distance left is in the status already")
    }

    @Test("a walk under way keeps its time left until its arrival")
    func timeLeftStandsUntilArrival() throws {
        let snapshot = Self.trail(fix: true, walk: Self.walk())
        let footer = try #require(Self.footer(snapshot, now: Self.written.addingTimeInterval(5399)))
        #expect(footer.lead == .text("\(WidgetFormat.timeLeft(seconds: 5400)) left"))
        #expect(footer.arrival != nil)
    }

    /// The distance left is in the status VoiceOver hears first, so the line
    /// draws it and does not say it again.
    @Test("a walk with no estimate says the distance left, and speaks nothing twice")
    func walkWithNoEstimateSaysDistance() throws {
        let footer = try #require(Self.footer(Self.trail(fix: true, walk: Self.walk(secondsLeft: nil))))
        #expect(footer.lead == .text("\(WidgetFormat.length(meters: 6000, locale: Self.locale)) left"))
        #expect(footer.arrival == nil)
        #expect(footer.spoken.isEmpty)
    }

    @Test("a follow with no walk says the distance to the route's end")
    func followSaysDistance() throws {
        let footer = try #require(Self.footer(Self.trail(fix: true)))
        #expect(footer.lead == .text("\(WidgetFormat.length(meters: 7500, locale: Self.locale)) left"))
        #expect(footer.arrival == nil)
        #expect(!footer.isPaused)
    }

    /// A paused walk's time left stands still, and it arrives no time that
    /// can be named.
    @Test("a paused walk is marked as paused, names no arrival, and keeps its estimate however late it is drawn")
    func pausedWalk() throws {
        let snapshot = Self.trail(fix: true, walk: Self.walk(state: .paused))
        for secondsOn: TimeInterval in [0, 86_400] {
            let footer = try #require(Self.footer(snapshot, now: Self.written.addingTimeInterval(secondsOn)))
            #expect(footer.isPaused)
            #expect(footer.lead == .text("\(WidgetFormat.timeLeft(seconds: 5400)) left"))
            #expect(footer.arrival == nil)
        }
    }

    @Test("a finished walk says so, and nothing about what is left")
    func finishedWalk() throws {
        let footer = try #require(Self.footer(Self.trail(fix: true, walk: Self.walk(state: .finished))))
        #expect(footer.lead == .text("Finished"))
        #expect(footer.arrival == nil)
        #expect(footer.spoken == [.words("Finished")])
    }

    /// Before a first match there is no position, so no distance left, and
    /// without an estimate the line would have only the trail's length to
    /// say, which is a chip already.
    @Test("a walk with neither a position nor an estimate has no bottom line")
    func walkWithNothingToSay() {
        #expect(Self.footer(Self.trail(walk: Self.walk(secondsLeft: nil))) == nil)
    }

    // MARK: A recording

    @Test("a recording leads with its clock, ticked on from where the payload left it")
    func recordingLeadsWithItsClock() {
        let snapshot = Self.recording()
        let footer = TrailWidgetFooter(recording: snapshot, shown: 3, locale: Self.locale)
        #expect(footer.lead == .clock(start: Self.written.addingTimeInterval(-1740)))
        #expect(footer.lead == .clock(start: snapshot.clockStart))
        #expect(!footer.isPaused)
        #expect(footer.arrival == nil)
        // The clock that is drawn, for VoiceOver too.
        #expect(footer.spoken == [
            .clock(label: "Elapsed", start: snapshot.clockStart, written: WidgetFormat.duration(seconds: 1740)),
        ])
    }

    /// The small size's header has room for two chips. The third stands on
    /// the bottom line, so every size shows all three and none shows one
    /// twice.
    @Test("the bottom line carries the chip the header had no room for, and no other")
    func recordingCarriesTheHeadersOverflow() {
        let snapshot = Self.recording()
        let all = snapshot.metrics(limit: 3, locale: Self.locale)
        #expect(all.map(\.kind) == [.ascent, .distance, .averageSpeed])

        let small = TrailWidgetFooter(recording: snapshot, shown: 2, locale: Self.locale)
        #expect(small.metric == all.last)
        #expect(snapshot.metrics(limit: 2, locale: Self.locale) + [small.metric].compactMap(\.self) == all)

        let larger = TrailWidgetFooter(recording: snapshot, shown: 3, locale: Self.locale)
        #expect(larger.metric == nil)
    }

    @Test("a recording with no speed yet has no chip on its bottom line")
    func recordingWithNoSpeed() {
        let footer = TrailWidgetFooter(recording: Self.recording(speed: nil), shown: 2, locale: Self.locale)
        #expect(footer.metric == nil)
    }

    // MARK: Speech

    /// Where the walk stands, what the bottom line adds to that, the chips,
    /// the chip the bottom line carries, then the weather.
    @Test("the bottom line is spoken after the status, and its chip after the header's")
    func speechOrder() {
        let recording = Self.recording()
        let footer = TrailWidgetFooter(recording: recording, shown: 2, locale: Self.locale)
        let spoken = TrailWidgetSpeech.value(
            status: "300 pts",
            metrics: recording.metricsAccessibilityText(limit: 2, locale: Self.locale),
            weather: nil,
            footer: footer
        )
        let chips = recording.metrics(limit: 3, locale: Self.locale).map(\.accessibilityPhrase)
        let elapsed = "Elapsed \(WidgetFormat.duration(seconds: 1740))"
        #expect(spoken == (["300 pts", elapsed] + chips).joined(separator: ", "))
    }

    /// A paused recording is redrawn hours apart, and its clock is drawn
    /// counting all the while.
    @Test("a recording's clock goes on counting for VoiceOver, between the status and the chips")
    func recordingClockIsSpokenLive() throws {
        let recording = Self.recording()
        let spoken = TrailWidgetSpeech.spoken(
            status: "300 pts",
            metrics: recording.metricsAccessibilityText(limit: 2, locale: Self.locale),
            weather: nil,
            footer: TrailWidgetFooter(recording: recording, shown: 2, locale: Self.locale)
        )
        let live = try #require(spoken.live)
        let chips = recording.metrics(limit: 3, locale: Self.locale).map(\.accessibilityPhrase)
        #expect(live.lead == "300 pts, Elapsed ")
        #expect(live.start == recording.clockStart)
        #expect(live.rest == ", " + chips.joined(separator: ", "))
    }

    @Test("a trail's bottom line is words alone")
    func trailSpeechHasNoClock() throws {
        let footer = try #require(Self.footer(Self.trail(fix: true, walk: Self.walk())))
        let spoken = TrailWidgetSpeech.spoken(
            status: "40 percent hiked",
            metrics: "Ascent 420 m",
            weather: nil,
            footer: footer
        )
        #expect(spoken.live == nil)
        #expect(spoken.words.hasPrefix("40 percent hiked, "))
        #expect(spoken.words.hasSuffix(", Ascent 420 m"))
    }

    @Test("a widget with no bottom line is spoken as it was")
    func speechWithNoFooter() {
        let spoken = TrailWidgetSpeech.value(status: "2.6 km", metrics: "Ascent 420 m", weather: nil)
        #expect(spoken == "2.6 km, Ascent 420 m")
    }
}
