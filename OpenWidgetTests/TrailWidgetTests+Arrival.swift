//
//  TrailWidgetTests+Arrival.swift
//  OpenWidgetTests
//
//  The timeline's entry at a walk's arrival. The Trail Stats widget states
//  when a walk is due ("arrive about 16:40"), the app may publish nothing
//  more, and the timeline's own reload can be six hours away. So the moment
//  the estimate goes out of date is an entry of its own, which WidgetKit
//  shows on time with no reload: the way a temperature leaves the corner.
//

import Foundation
import OpenHikesShared
import Testing
import WidgetKit

// swiftlint:disable no_magic_numbers

extension TrailWidgetStoreSuites.TrailWidgetTests {
    private static let written = Date(timeIntervalSince1970: 1_750_000_000)
    /// When the payload is too old for the way ahead: `TrailWidgetTests+PositionAge`.
    private static let tooOld = written.addingTimeInterval(30 * 60)
    private static let locale = Locale(identifier: "de_DE")

    /// A trail with a walk on it that is `secondsLeft` from its end.
    private static func walkedSnapshot(
        secondsLeft: TimeInterval? = 1680,
        state: SharedTrailSnapshot.Walk.State = .active
    ) -> SharedTrailSnapshot {
        var trail = snapshot()
        trail.walk = SharedTrailSnapshot.Walk(
            state: state,
            coveredFraction: 0.6,
            furthestDistanceMeters: 2520,
            activeSeconds: 2520,
            startedAt: written.addingTimeInterval(-2520),
            secondsLeft: secondsLeft,
            metersLeft: 1680
        )
        trail.updatedAt = written
        return trail
    }

    private static func detail(of entry: TrailWidgetEntry) throws -> String {
        let snapshot = try #require(entry.snapshot)
        return try #require(TrailStatsPresentation(trail: snapshot, now: entry.date, locale: locale).detail)
    }

    @Test("a walk's arrival is an entry of its own, at which the estimate is gone")
    func arrivalHasAnEntry() throws {
        SharedStore.save(Self.walkedSnapshot())
        let now = Self.written.addingTimeInterval(60)
        let arrival = Self.written.addingTimeInterval(1680)

        let timeline = TrailWidgetProvider.timeline(from: TrailWidgetProvider.currentEntry(date: now))

        try #require(timeline.entries.map(\.date) == [now, arrival, Self.tooOld])
        let first = timeline.entries[0], due = timeline.entries[1]
        #expect(try Self.detail(of: first).contains("arrive about"))
        #expect(try !Self.detail(of: due).contains("arrive about"), "the hiker was due at this entry's date")
        #expect(due.snapshot == first.snapshot, "nothing else about the trail changes")
    }

    @Test("an arrival already behind the timeline adds no entry")
    func pastArrivalAddsNoEntry() {
        SharedStore.save(Self.walkedSnapshot())

        let arrival = Self.written.addingTimeInterval(1680)
        let timeline = TrailWidgetProvider.timeline(from: TrailWidgetProvider.currentEntry(date: arrival))

        #expect(timeline.entries.map(\.date) == [arrival, Self.tooOld])
    }

    @Test("a walk that promises no arrival adds no entry", arguments: [
        SharedTrailSnapshot.Walk.State.paused, .finished,
    ])
    func noArrivalNoEntry(state: SharedTrailSnapshot.Walk.State) {
        SharedStore.save(Self.walkedSnapshot(state: state))
        let halted = TrailWidgetProvider.currentEntry(date: Self.written)
        #expect(TrailWidgetProvider.timeline(from: halted).entries.count == 1)

        SharedStore.save(Self.walkedSnapshot(secondsLeft: nil))
        let withoutEstimate = TrailWidgetProvider.currentEntry(date: Self.written)
        #expect(TrailWidgetProvider.timeline(from: withoutEstimate).entries.count == 1)
    }

    @Test("a recording's timeline has no arrival to schedule")
    func recordingHasNoArrivalEntry() throws {
        defer { try? SharedStore.clearRecording() }
        SharedStore.save(Self.walkedSnapshot())
        try SharedStore.saveRecording(Self.recordingSnapshot())

        let entry = TrailWidgetProvider.currentEntry(date: Self.written)
        #expect(TrailWidgetProvider.timeline(from: entry).entries.count == 1)
    }
}

// swiftlint:enable no_magic_numbers
