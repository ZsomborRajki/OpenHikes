//
//  TrailWidgetWeatherTests+Subject.swift
//  OpenWidgetTests
//
//  Which widget the temperature is drawn on: there is one reading, about whatever
//  the app's badge last showed, and there can be several widgets. Each case is
//  asserted of the entry and of what VoiceOver reads for it.
//
//  An extension, so that the parent's `init()` resets the App Group before each
//  test and its trait runs them one at a time, against the one container.
//

import Foundation
import OpenHikesShared
import Testing
import WidgetKit

extension TrailWidgetStoreSuites.TrailWidgetWeatherTests {
    private static let ridge = TrailWidgetStoreSuites.TrailWidgetTests.snapshot(
        hikeID: UUID(),
        title: "Watzmann Ridge"
    )
    private static let cityTrail = TrailWidgetStoreSuites.TrailWidgetTests.snapshot(
        hikeID: UUID(),
        title: "Gellért Hill"
    )

    private static func pinBothTrails() {
        SharedStore.saveTrailSnapshot(ridge)
        SharedStore.saveTrailSnapshot(cityTrail)
    }

    @discardableResult private static func publish(
        about subject: SharedWeatherReading.Subject,
        celsius: Double = 12
    ) throws -> SharedWeatherReading {
        let reading = try #require(Self.reading(ageMinutes: 5, about: subject, celsius: celsius))
        SharedStore.saveWeatherReading(reading)
        return reading
    }

    /// Built as `TrailWidgetContent` builds it, from the entry's own `weather`.
    private static func spoken(_ entry: TrailWidgetEntry) throws -> String {
        let snapshot = try #require(entry.snapshot)
        return TrailWidgetSpeech.spoken(
            status: snapshot.spokenProgressStatusText(),
            metrics: TrailWidgetMetric.accessibilityText(for: snapshot.metrics(limit: 2)),
            weather: entry.weather
        ).words
    }

    // MARK: Two pinned trails, one reading

    @Test("a reading is drawn beside the trail it was taken for and no other")
    func aReadingIsDrawnOnlyBesideItsOwnTrail() throws {
        Self.pinBothTrails()
        let reading = try Self.publish(about: .trail(hikeID: Self.ridge.hikeID))

        let ridgeEntry = TrailWidgetProvider.currentEntry(date: Self.now, pinnedTo: Self.ridge.hikeID)
        let cityEntry = TrailWidgetProvider.currentEntry(date: Self.now, pinnedTo: Self.cityTrail.hikeID)

        #expect(ridgeEntry.weather?.formatted() == reading.formatted())
        #expect(try Self.spoken(ridgeEntry).contains(reading.spoken()))
        #expect(cityEntry.snapshot?.title == "Gellért Hill", "the city trail is still drawn")
        #expect(cityEntry.weather == nil, "but not with the ridge's temperature in its corner")
        #expect(try !Self.spoken(cityEntry).contains(reading.spoken()))
    }

    @Test("a new focus moves the temperature to the trail it is now about")
    func aNewFocusMovesTheTemperature() throws {
        Self.pinBothTrails()
        try Self.publish(about: .trail(hikeID: Self.ridge.hikeID), celsius: 4)
        let after = try Self.publish(about: .trail(hikeID: Self.cityTrail.hikeID), celsius: 24)

        let ridgeEntry = TrailWidgetProvider.currentEntry(date: Self.now, pinnedTo: Self.ridge.hikeID)
        let cityEntry = TrailWidgetProvider.currentEntry(date: Self.now, pinnedTo: Self.cityTrail.hikeID)

        #expect(ridgeEntry.weather == nil)
        #expect(try !Self.spoken(ridgeEntry).contains(after.spoken()))
        #expect(cityEntry.weather?.formatted() == after.formatted())
        #expect(try Self.spoken(cityEntry).contains(after.spoken()))
    }

    /// A search for a city takes the badge there. And the widget cannot compare the
    /// hiker's position with a trail: the app does, and files a reading along the
    /// selected trail under the trail.
    @Test(
        "a searched place's reading, or the hiker's, is drawn beside no trail",
        arguments: [SharedWeatherReading.Subject.place, .hiker]
    )
    func aReadingAboutNoTrailIsDrawnBesideNone(subject: SharedWeatherReading.Subject) throws {
        Self.pinBothTrails()
        SharedStore.save(Self.ridge)
        let reading = try Self.publish(about: subject)

        let entries = [
            TrailWidgetProvider.currentEntry(date: Self.now),
            TrailWidgetProvider.currentEntry(date: Self.now, pinnedTo: Self.ridge.hikeID),
            TrailWidgetProvider.currentEntry(date: Self.now, pinnedTo: Self.cityTrail.hikeID),
        ]

        for entry in entries {
            #expect(entry.snapshot != nil)
            #expect(entry.weather == nil)
            #expect(try !Self.spoken(entry).contains(reading.spoken()))
        }
    }

    @Test("a reading about another trail schedules no emptying")
    func aReadingAboutAnotherTrailSchedulesNothing() throws {
        Self.pinBothTrails()
        try Self.publish(about: .trail(hikeID: Self.ridge.hikeID))

        let entry = TrailWidgetProvider.currentEntry(date: Self.now, pinnedTo: Self.cityTrail.hikeID)
        let timeline = TrailWidgetProvider.timeline(from: entry)

        #expect(timeline.entries.count == 1)
        #expect(timeline.entries.first?.weather == nil)
    }

    // MARK: The recording

    /// A recording points the badge at the hiker, so a reading about a trail or a
    /// place is one from before it began.
    @Test("a recording drops a reading about a trail or a place")
    func aRecordingDropsAReadingAboutSomewhereElse() throws {
        SharedStore.save(Self.ridge)
        try SharedStore.saveRecording(TrailWidgetStoreSuites.TrailWidgetTests.recordingSnapshot())

        for subject in [SharedWeatherReading.Subject.trail(hikeID: Self.ridge.hikeID), .place] {
            try Self.publish(about: subject)

            let entry = TrailWidgetProvider.currentEntry(date: Self.now)

            #expect(entry.recordingSnapshot != nil)
            #expect(entry.weather == nil, "a reading about \(subject)")
        }
    }
}
