//
//  TrailWidgetTests+PositionAge.swift
//  OpenWidgetTests
//
//  The timeline's entry at which the hiker's position is too old, and what both
//  widgets say from then on. The app may write nothing more, and the timeline's
//  own reload, hours away, reads the same payload again.
//

import Foundation
import OpenHikesShared
import Testing
import WidgetKit

// swiftlint:disable no_magic_numbers

extension TrailWidgetStoreSuites.TrailWidgetTests {
    private static let taken = Date(timeIntervalSince1970: 1_750_000_000)
    private static let tooOld = taken.addingTimeInterval(30 * 60)

    private static func followed(
        walk state: SharedTrailSnapshot.Walk.State? = nil,
        secondsLeft: TimeInterval = 4 * 60 * 60,
        isOnTheTrail: Bool = true
    ) -> SharedTrailSnapshot {
        var trail = snapshot(
            liveFix: isOnTheTrail ? SharedTrailSnapshot.LiveFix(
                coordinate: .init(latitude: 47.6320, longitude: 12.8620),
                distanceAlongRouteMeters: 2100,
                offRouteMeters: 4,
                timestamp: taken,
                elevationMeters: 740
            ) : nil
        )
        trail.walk = state.map { state in
            SharedTrailSnapshot.Walk(
                state: state,
                coveredFraction: 0.6,
                furthestDistanceMeters: 2520,
                activeSeconds: 2520,
                startedAt: taken.addingTimeInterval(-2520),
                secondsLeft: secondsLeft,
                metersLeft: 1680,
                ascentLeftMeters: 90
            )
        }
        trail.updatedAt = taken
        return trail
    }

    private static func timeline(readAt date: Date) -> Timeline<TrailWidgetEntry> {
        TrailWidgetProvider.timeline(from: TrailWidgetProvider.currentEntry(date: date))
    }

    private static func stats(of entry: TrailWidgetEntry) throws -> TrailStatsPresentation {
        TrailStatsPresentation(trail: try #require(entry.snapshot), now: entry.date)
    }

    // MARK: When

    @Test("the hiker leaves the trail at an entry of its own, and the trail stays")
    func oldPositionHasAnEntry() throws {
        let trail = Self.followed()
        SharedStore.save(trail)
        let now = Self.taken.addingTimeInterval(60)

        let entries = Self.timeline(readAt: now).entries

        try #require(entries.map(\.date) == [now, Self.tooOld])
        #expect(entries[0].subject == .trail(trail))
        var alone = trail
        alone.liveFix = nil
        #expect(entries[1].subject == .trail(alone))
        #expect(entries[1].deepLinkURL == entries[0].deepLinkURL)
    }

    @Test("a position that is too old when the timeline is made is in no entry", arguments: [0, 8 * 60 * 60])
    func positionAlreadyTooOld(late: TimeInterval) {
        SharedStore.save(Self.followed(walk: .active))

        let entries = Self.timeline(readAt: Self.tooOld.addingTimeInterval(late)).entries

        #expect(entries.map { $0.snapshot?.liveFix } == [nil])
        #expect(entries.map { $0.snapshot?.arrival } == [nil])
        #expect(entries.map { $0.snapshot?.progressFraction } == [0.6])
    }

    @Test("a pinned widget lets go of the hiker as one that follows the selection does")
    func pinnedTrailDropsThePosition() throws {
        let trail = Self.followed()
        SharedStore.save(trail)

        let entry = TrailWidgetProvider.currentEntry(date: Self.tooOld, pinnedTo: trail.hikeID)

        #expect(try #require(entry.snapshot).liveFix == nil)
    }

    /// The temperature expires three hours after it was taken, so here 12, 20 or
    /// 120 minutes after the fix.
    @Test(
        "the temperature, the arrival and the position each leave at their own moment, in any order",
        arguments: [-168, -160, -60] as [Double], [15, 25, 60, 240] as [Double]
    )
    func momentsComeInAnyOrder(weatherMinutes: Double, arrivalMinutes: Double) throws {
        for isOnTheTrail in [true, false] {
            let trail = Self.followed(walk: .active, secondsLeft: arrivalMinutes * 60, isOnTheTrail: isOnTheTrail)
            try Self.expectMoments(of: trail, weatherMinutes: weatherMinutes, arrivalMinutes: arrivalMinutes)
        }
    }

    private static func expectMoments(
        of trail: SharedTrailSnapshot,
        weatherMinutes: Double,
        arrivalMinutes: Double
    ) throws {
        defer { SharedStore.clearWeatherReading() }
        SharedStore.save(trail)
        let reading = try #require(
            SharedWeatherReading(
                temperatureCelsius: 12,
                capturedAt: taken.addingTimeInterval(weatherMinutes * 60),
                subject: .trail(hikeID: trail.hikeID)
            )
        )
        SharedStore.saveWeatherReading(reading)
        // An arrival goes with the position it was worked out from.
        let arrival = min(taken.addingTimeInterval(arrivalMinutes * 60), tooOld)
        let moments = Set([reading.expiresAt, arrival, tooOld]).sorted()

        for minutes in [10, 22, 45, 600] as [Double] {
            let readAt = taken.addingTimeInterval(minutes * 60)

            let entries = timeline(readAt: readAt).entries

            #expect(entries.map(\.date) == [readAt] + moments.filter { $0 > readAt })
            for entry in entries {
                let drawn = try #require(entry.snapshot)
                let footer = TrailWidgetFooter(trail: drawn, now: entry.date)
                let detail = try Self.stats(of: entry).detail
                #expect((entry.weather != nil) == (entry.date < reading.expiresAt), "\(entry.date)")
                #expect(drawn.liveFix == (entry.date < tooOld ? trail.liveFix : nil), "\(entry.date)")
                #expect((footer?.arrival != nil) == (entry.date < arrival), "\(entry.date)")
                #expect((detail?.contains("arrive about") == true) == (entry.date < arrival), "\(entry.date)")
            }
        }
    }

    @Test("a recording over a trail with an old position is left alone")
    func recordingHasNoSuchLimit() throws {
        defer { try? SharedStore.clearRecording() }
        SharedStore.save(Self.followed(walk: .active))
        let recording = Self.recordingSnapshot()
        try SharedStore.saveRecording(recording)

        let entries = Self.timeline(readAt: Self.taken).entries

        #expect(entries.map(\.subject) == [.recording(recording)])
        #expect(entries.first?.advanced(to: .distantFuture).subject == .recording(recording))
    }

    // MARK: What is left to say

    @Test("with the position too old, a followed trail reads as one nobody is on")
    func followedTrailReadsAsTheTrail() throws {
        SharedStore.save(Self.followed())
        let entry = TrailWidgetProvider.currentEntry(date: Self.tooOld)
        let trail = try #require(entry.snapshot)

        #expect(trail.metrics(limit: 3).map(\.kind) == [.ascent, .length])
        #expect(trail.progressStatusText == nil)
        #expect(TrailWidgetFooter(trail: trail, now: entry.date) == nil)
        #expect(entry.subject.progress == nil)
        #expect(entry.subject.status == WidgetFormat.length(meters: 4200))
        #expect(try Self.stats(of: entry) == TrailStatsPresentation(trail: Self.snapshot(), now: entry.date))
    }

    @Test("a walk under way then says how much is hiked, once, and nothing of the way ahead")
    func activeWalkSaysWhatIsHiked() throws {
        SharedStore.save(Self.followed(walk: .active))
        let entry = TrailWidgetProvider.currentEntry(date: Self.tooOld)
        let trail = try #require(entry.snapshot)

        #expect(TrailWidgetFooter(trail: trail, now: entry.date) == nil)
        #expect(entry.subject.status == "60% hiked")
        #expect(entry.subject.progress?.fraction == 0.6)

        let stats = try Self.stats(of: entry)
        #expect(stats.heading == .text(WidgetFormat.length(meters: 4200)))
        #expect(stats.detail == nil, "the length is the heading")
        #expect(stats.chips.map(\.kind) == [.ascent, .descent])
        #expect(stats.progress?.fraction == 0.6)
        #expect(stats.lines.count == 1)
        #expect(stats.grid.map(\.kind) == [.highPoint, .lowPoint, .elapsed, .distance])
        for size in [TrailStatsPresentation.Detail.lines, .grid] {
            let spoken = stats.spokenValue(showing: size, weather: nil).words
            #expect(spoken.contains("60 percent hiked"), "\(spoken)")
            #expect(spoken.components(separatedBy: " long").count == 2, "\(spoken)")
            #expect(!spoken.contains("left"), "\(spoken)")
            #expect(!spoken.contains("arrive"), "\(spoken)")
            #expect(!spoken.contains(" now"), "\(spoken)")
        }
    }

    @Test("a paused walk goes on saying all it said but where the hiker is")
    func pausedWalkSaysTheSame() throws {
        SharedStore.save(Self.followed(walk: .paused))
        let fresh = TrailWidgetProvider.currentEntry(date: Self.taken)
        let entry = TrailWidgetProvider.currentEntry(date: Self.taken.addingTimeInterval(86_400))
        let trail = try #require(entry.snapshot)

        #expect(trail.liveFix == nil)
        #expect(entry.subject.status == fresh.subject.status)
        #expect(entry.subject.status.contains("Paused"))
        #expect(
            try TrailWidgetFooter(trail: trail, now: entry.date)
                == TrailWidgetFooter(trail: #require(fresh.snapshot), now: fresh.date)
        )
        let stats = try Self.stats(of: entry), before = try Self.stats(of: fresh)
        #expect(stats.stateGlyph == .paused)
        #expect(stats.heading == before.heading)
        #expect(stats.detail == before.detail)
        #expect(stats.progress == before.progress)
        #expect(stats.lines.first == before.lines.first, "what is still to climb")
        #expect(before.lines.last?.text.contains(" now") == true)
        #expect(stats.lines.last?.text.contains(" now") == false)
        #expect(!stats.grid.contains { $0.kind == .currentElevation })
    }
}

// swiftlint:enable no_magic_numbers
