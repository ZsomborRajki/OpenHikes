//
//  TrailWidgetWeatherTests.swift
//  OpenWidgetTests
//
//  The temperature in the widget's corner. There is one reading, in a file every
//  placed widget reads, so whether to draw it is asked of the entry, against the
//  entry's own date (`TrailWidgetEntry.weather`).
//

import Foundation
import OpenHikesShared
import Testing
import WidgetKit

extension TrailWidgetStoreSuites {
@Suite("Trail widget weather", .serialized)
struct TrailWidgetWeatherTests {
    static let now = Date(timeIntervalSince1970: 1_750_000_000)

    /// Optional because the initializer is, and unwrapped at each call: a change
    /// that refused `12` too would fail a test by name and not crash the bundle.
    static func reading(
        ageMinutes: Double,
        about subject: SharedWeatherReading.Subject,
        celsius: Double = 12
    ) -> SharedWeatherReading? {
        SharedWeatherReading(
            temperatureCelsius: celsius,
            capturedAt: now.addingTimeInterval(-ageMinutes * 60),
            subject: subject
        )
    }

    @discardableResult private static func selectTrailWithReading(ageMinutes: Double) throws -> SharedWeatherReading {
        let trail = TrailWidgetTests.snapshot()
        SharedStore.save(trail)
        let reading = try #require(Self.reading(ageMinutes: ageMinutes, about: .trail(hikeID: trail.hikeID)))
        SharedStore.saveWeatherReading(reading)
        return reading
    }

    init() {
        SharedStore.clearWeatherReading()
        SharedStore.clear()
        try? SharedStore.clearRecording()
    }

    // MARK: What the entry carries

    @Test("a fresh reading reaches the entry")
    func freshReadingReachesTheEntry() throws {
        try Self.selectTrailWithReading(ageMinutes: 20)

        let entry = TrailWidgetProvider.currentEntry(date: Self.now)

        #expect(try #require(entry.weather).temperatureCelsius == 12)
    }

    @Test("a reading past its age is dropped rather than drawn")
    func staleReadingIsDropped() throws {
        try Self.selectTrailWithReading(ageMinutes: 3 * 60 + 1)

        #expect(TrailWidgetProvider.currentEntry(date: Self.now).weather == nil)
    }

    @Test("the age is measured against the entry's date")
    func ageIsMeasuredAgainstTheEntryDate() throws {
        try Self.selectTrailWithReading(ageMinutes: 170)

        #expect(TrailWidgetProvider.currentEntry(date: Self.now).weather != nil)
        #expect(
            TrailWidgetProvider
                .currentEntry(date: Self.now.addingTimeInterval(20 * 60))
                .weather == nil
        )
    }

    /// A reading about the hiker is the recording's own.
    @Test("a recording keeps the temperature about the hiker")
    func recordingKeepsTheTemperature() throws {
        SharedStore.save(TrailWidgetTests.snapshot())
        SharedStore.saveWeatherReading(try #require(Self.reading(ageMinutes: 5, about: .hiker)))
        try SharedStore.saveRecording(
            SharedRecordingSnapshot(
                sessionID: UUID(),
                startedAt: Self.now.addingTimeInterval(-600),
                distanceMeters: 900,
                pointCount: 40,
                polyline: [.init(latitude: 47.63, longitude: 12.86)]
            )
        )

        let entry = TrailWidgetProvider.currentEntry(date: Self.now)

        #expect(entry.snapshot == nil, "the recording takes the trail")
        #expect(entry.weather != nil, "but not the conditions")
    }

    // MARK: When the timeline comes back

    @Test("the timeline wakes when the reading goes off")
    func timelineWakesAtExpiry() {
        let expiry = Self.now.addingTimeInterval(40 * 60)

        let next = TrailWidgetProvider.nextReload(after: Self.now, weatherExpiresAt: expiry)

        #expect(next == expiry)
    }

    @Test("a distant or past expiry leaves the schedule alone")
    func expiryOnlyMovesTheDateEarlier() {
        let scheduled = TrailWidgetProvider.nextReload(after: Self.now)

        #expect(
            TrailWidgetProvider.nextReload(
                after: Self.now,
                weatherExpiresAt: Self.now.addingTimeInterval(7 * 24 * 3600)
            ) == scheduled
        )
        #expect(
            TrailWidgetProvider.nextReload(
                after: Self.now,
                weatherExpiresAt: Self.now.addingTimeInterval(-60)
            ) == scheduled
        )
    }

    @Test("the recording cadence and the expiry take whichever is sooner")
    func recordingTakesTheSooner() {
        let soon = Self.now.addingTimeInterval(5 * 60)

        #expect(
            TrailWidgetProvider.nextReload(
                after: Self.now,
                recording: true,
                weatherExpiresAt: soon
            ) == soon
        )
        #expect(
            TrailWidgetProvider.nextReload(
                after: Self.now,
                recording: true,
                weatherExpiresAt: Self.now.addingTimeInterval(60 * 60)
            ) == TrailWidgetProvider.nextReload(after: Self.now, recording: true)
        )
    }

    /// A reload is only a request, which WidgetKit defers for a widget over its
    /// budget or a phone in Low Power Mode, so the entry with an empty corner is in
    /// the timeline already.
    @Test("the timeline carries the entry that draws no temperature")
    func timelineCarriesTheEmptiedEntry() throws {
        let reading = try Self.selectTrailWithReading(ageMinutes: 20)

        let timeline = TrailWidgetProvider.timeline(from: TrailWidgetProvider.currentEntry(date: Self.now))

        #expect(timeline.entries.count == 2)
        let dropped = try #require(timeline.entries.last)
        #expect(dropped.date == reading.expiresAt)
        #expect(dropped.weather == nil, "the corner empties on time whether or not the reload lands")
        #expect(dropped.snapshot?.hikeID == timeline.entries.first?.snapshot?.hikeID)
    }

    @Test("an expired reading adds no second entry")
    func expiredReadingAddsNoEntry() throws {
        try Self.selectTrailWithReading(ageMinutes: SharedWeatherReading.maximumAge / 60 + 10)

        let timeline = TrailWidgetProvider.timeline(from: TrailWidgetProvider.currentEntry(date: Self.now))

        #expect(timeline.entries.count == 1)
    }

    // MARK: What VoiceOver gets

    @Test("the spoken value carries the status, the chips and the temperature")
    func spokenValueCarriesEverything() throws {
        let reading = try #require(Self.reading(ageMinutes: 5, about: .hiker))
        let spoken = TrailWidgetSpeech.spoken(
            status: "62% hiked · 1.4 km left",
            metrics: "Ascent 420 m, Length 2.6 km",
            weather: reading
        ).words

        #expect(spoken.hasPrefix("62% hiked"))
        #expect(spoken.contains("Ascent 420 m"))
        #expect(spoken.contains(reading.spoken()))
    }

    /// The trail's length is a chip, and the status falls back to it when there is
    /// no live fix, so the spoken value is built from `spokenProgressStatusText`.
    @Test("a figure that is already a chip is not spoken twice")
    func nothingIsSaidTwice() {
        let snapshot = TrailWidgetTests.snapshot()
        let length = WidgetFormat.length(meters: snapshot.totalDistanceMeters, width: .wide)
        let chips = TrailWidgetMetric.accessibilityText(for: snapshot.metrics(limit: 2))

        let spoken = TrailWidgetSpeech.spoken(
            status: snapshot.spokenProgressStatusText(),
            metrics: chips,
            weather: nil
        ).words

        #expect(spoken == chips, "the status line's fallback is the length again, short or in words")
        #expect(spoken.components(separatedBy: length).count == 2, "once, from the chip")
    }

    @Test("a recording's distance is spoken once, and its point count survives")
    func recordingSaysItsDistanceOnce() {
        let recording = SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: Self.now.addingTimeInterval(-3600),
            distanceMeters: 1400,
            pointCount: 320,
            polyline: [.init(latitude: 47.5, longitude: 12.9)],
            elevationGainMeters: 180
        )
        let walked = WidgetFormat.length(meters: 1400, width: .wide)
        let chips = TrailWidgetMetric.accessibilityText(for: recording.metrics(limit: 2))

        let spoken = TrailWidgetSpeech.spoken(
            status: recording.pointCountText,
            metrics: chips,
            weather: nil
        ).words

        #expect(spoken == "320 pts, \(chips)")
        #expect(spoken.components(separatedBy: walked).count == 2)
    }

    @Test("nothing is announced for a figure that is missing")
    func missingFiguresAreOmitted() {
        #expect(
            TrailWidgetSpeech.spoken(status: "2.6 km", metrics: "", weather: nil).words == "2.6 km"
        )
        #expect(TrailWidgetSpeech.spoken(status: "", metrics: "", weather: nil).words.isEmpty)
    }
}
}
