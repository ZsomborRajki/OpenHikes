//
//  LibraryHistoryTests.swift
//  OpenHikesTests
//
//  What the library's *History* lists, and in what order. It lists what
//  *Totals* counts and nothing else, so each rule here is one of that
//  screen's, seen as rows: see `LibraryHistory.swift`.
//

import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Library history")
struct LibraryHistoryTests {
    private static let calendar: Calendar = {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return utc
    }()

    /// The last moment of 2026, by which everything dated in these tests,
    /// but for the one made on purpose after it, has begun.
    private static let endOf2026 = date(2026, 12, 31).addingTimeInterval(86_399)

    private static func date(_ year: Int, _ month: Int, _ day: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }

    private static func hike(
        on date: Date,
        meters: Double = 8000,
        id: UUID = UUID(),
        clock: Bool = true,
        clockLasting: TimeInterval = 3 * 3600,
        community: Bool = false
    ) -> LibraryHikeFacts {
        LibraryHikeFacts(
            hikeID: id,
            title: "Walk",
            date: date,
            distanceMeters: meters,
            climbMeters: 100,
            highestMeters: 1000,
            movingSeconds: clock ? 3600 : nil,
            clock: clock ? DateInterval(start: date, duration: clockLasting) : nil,
            isFromCommunity: community
        )
    }

    private static func walk(
        of hikeID: UUID,
        on date: Date,
        covered: Double = 2000,
        fraction: Double = 0.5,
        lasting: TimeInterval = 1800,
        recordingsOwn: Bool = false,
        id: UUID? = UUID()
    ) -> LibraryWalkFacts {
        LibraryWalkFacts(
            hikeID: hikeID,
            startedAt: date,
            endedAt: date.addingTimeInterval(lasting),
            coveredMeters: covered,
            walkedMeters: covered,
            activeSeconds: lasting,
            climbMeters: 0,
            isRecordingsOwn: recordingsOwn,
            trailHasChanged: false,
            walkID: id,
            coveredFraction: fraction
        )
    }

    private static func history(
        hikes: [LibraryHikeFacts],
        walks: [LibraryWalkFacts] = [],
        asOf date: Date = endOf2026
    ) -> LibraryHistory {
        LibraryHistory(hikes: hikes, walks: walks, asOf: date, calendar: calendar)
    }

    private static func entries(of history: LibraryHistory) -> [LibraryHistory.Entry] {
        history.months.flatMap(\.entries)
    }

    @Test("a recording and a walk along a saved trail are a row each, newest first")
    func aHikeAndAWalkAreARowEach() {
        let trail = Self.hike(on: Self.date(2026, 3), clock: false)
        let recording = Self.hike(on: Self.date(2026, 5))
        let followed = Self.walk(of: trail.hikeID, on: Self.date(2026, 8), covered: 2680, fraction: 0.67)
        let history = Self.history(hikes: [trail, recording], walks: [followed])

        let entries = Self.entries(of: history)
        #expect(entries.map(\.hikeID) == [trail.hikeID, recording.hikeID])
        #expect(entries.first?.walk?.id == followed.walkID)
        #expect(entries.first?.walk?.coveredFraction == 0.67)
        #expect(entries.last?.walk == nil, "a recording is the hike, and opens it")
        #expect(entries.last?.distanceMeters == recording.distanceMeters)
        #expect(entries.last?.seconds == recording.movingSeconds)
    }

    @Test("a trail nobody has walked is not an activity")
    func anUnwalkedTrailIsNotListed() {
        let drawn = Self.hike(on: Self.date(2026, 3), clock: false)
        let saved = Self.hike(on: Self.date(2026, 4), community: true)
        #expect(Self.history(hikes: [drawn, saved]).isEmpty)
    }

    @Test("the walk a recording wrote of itself is not a second row")
    func aRecordingsOwnWalkIsNotListed() {
        let recording = Self.hike(on: Self.date(2026, 5))
        let own = Self.walk(of: recording.hikeID, on: recording.date, recordingsOwn: true)
        let entries = Self.entries(of: Self.history(hikes: [recording], walks: [own]))
        #expect(entries.count == 1)
        #expect(entries.first?.walk == nil)
    }

    /// *Record Instead* leaves such a pair: the walk that left its trail, and
    /// the recording that began with what it covered, over the same hours.
    @Test("a walk wholly inside the clock of a hike over it is that afternoon's second copy")
    func aWalkInsideAClockIsNotListed() {
        let trail = Self.hike(on: Self.date(2026, 3), clock: false)
        let recording = Self.hike(on: Self.date(2026, 6), clockLasting: 4 * 3600)
        let inside = Self.walk(of: trail.hikeID, on: recording.date.addingTimeInterval(600))
        let entries = Self.entries(of: Self.history(hikes: [trail, recording], walks: [inside]))
        #expect(entries.map(\.hikeID) == [recording.hikeID])
    }

    /// *Totals* counts half of this walk. Its row says all of it, as the
    /// summary the row opens does.
    @Test("a walk a clock overlapped in part keeps its own figures")
    func aPartlyOverlappedWalkKeepsItsFigures() throws {
        let trail = Self.hike(on: Self.date(2026, 3), clock: false)
        let start = Self.date(2026, 6)
        let recording = Self.hike(on: start.addingTimeInterval(1800), clockLasting: 3600)
        let walk = Self.walk(of: trail.hikeID, on: start, covered: 4000, lasting: 3600)
        let hikes = [trail, recording]

        let entry = try #require(Self.entries(of: Self.history(hikes: hikes, walks: [walk])).first { $0.walk != nil })
        #expect(entry.distanceMeters == 4000)
        #expect(entry.seconds == 3600)

        let outings = LibraryTotals.outings(hikes: hikes, walks: [walk], asOf: Self.endOf2026)
        let walked = outings.first(where: \.isWalk)
        let counted = try #require(walked)
        #expect(counted.distanceMeters.isApproximatelyEqual(to: 2000, absoluteTolerance: 0.001))
    }

    @Test("an activity that begins after now has not been made yet")
    func aFutureActivityIsNotListed() {
        let made = Self.hike(on: Self.date(2026, 5))
        let planned = Self.hike(on: Self.date(2027, 2))
        let entries = Self.entries(of: Self.history(hikes: [made, planned]))
        #expect(entries.map(\.hikeID) == [made.hikeID])
    }

    @Test("a walk that names no row is left out, since nothing could open it")
    func aWalkWithNoRowIsNotListed() {
        let trail = Self.hike(on: Self.date(2026, 3), clock: false)
        let unnamed = Self.walk(of: trail.hikeID, on: Self.date(2026, 8), id: nil)
        #expect(Self.history(hikes: [trail], walks: [unnamed]).isEmpty)
    }

    @Test("the list is as long as Totals says the hiker has activities")
    func theListIsAsLongAsTotalsCounts() {
        let trail = Self.hike(on: Self.date(2025, 9), clock: false)
        let hikes = [trail, Self.hike(on: Self.date(2025, 11)), Self.hike(on: Self.date(2026, 5))]
        let walks = [
            Self.walk(of: trail.hikeID, on: Self.date(2026, 2)),
            Self.walk(of: trail.hikeID, on: Self.date(2026, 7)),
            Self.walk(of: hikes[1].hikeID, on: hikes[1].date, recordingsOwn: true),
        ]
        let history = Self.history(hikes: hikes, walks: walks)
        let totals = LibraryTotals(hikes: hikes, walks: walks, asOf: Self.endOf2026, calendar: Self.calendar)
        #expect(history.count == 4)
        #expect(history.count == totals.allTime.outings)
    }

    @Test("a month is a section, newest first, and a month nothing was walked in has none")
    func monthsAreSections() {
        let trail = Self.hike(on: Self.date(2026, 1), clock: false)
        let hikes = [trail, Self.hike(on: Self.date(2026, 5, 3)), Self.hike(on: Self.date(2025, 12, 31))]
        let walks = [
            Self.walk(of: trail.hikeID, on: Self.date(2026, 5, 20)),
            Self.walk(of: trail.hikeID, on: Self.date(2026, 5, 1)),
        ]
        let history = Self.history(hikes: hikes, walks: walks)

        #expect(history.months.map(\.entries.count) == [3, 1])
        #expect(history.months.first?.interval.start == Self.date(2026, 5, 1))
        #expect(history.months.first?.entries.map(\.date) == [
            Self.date(2026, 5, 20), Self.date(2026, 5, 3), Self.date(2026, 5, 1),
        ])
        #expect(history.months.last?.interval.start == Self.date(2025, 12, 1))
    }

    @Test("a month is named with its year, in the hiker's own calendar")
    func aMonthIsNamedWithItsYear() throws {
        let history = Self.history(hikes: [Self.hike(on: Self.date(2026, 5, 31))])
        let month = try #require(history.months.first)
        #expect(history.name(of: month, locale: Locale(identifier: "en_US")) == "May 2026")
        #expect(history.name(of: month, locale: Locale(identifier: "de_DE")) == "Mai 2026")
    }

    @Test("an empty library has no months")
    func anEmptyLibraryHasNoMonths() {
        let history = Self.history(hikes: [])
        #expect(history.isEmpty)
        #expect(history.months.isEmpty)
    }

    /// iCloud brings a walk's row before its trail's, and *Totals* counts
    /// the walk from that moment.
    @Test("a walk whose trail the library does not hold is listed as Totals counts it, and says it has no trail")
    func aWalkWithoutItsTrailIsListed() throws {
        let trail = Self.hike(on: Self.date(2026, 1), clock: false)
        let held = Self.walk(of: trail.hikeID, on: Self.date(2026, 5))
        let early = Self.walk(of: UUID(), on: Self.date(2026, 8), covered: 2680, fraction: 0.67)
        let history = Self.history(hikes: [trail], walks: [held, early])
        let totals = LibraryTotals(hikes: [trail], walks: [held, early], asOf: Self.endOf2026, calendar: Self.calendar)

        #expect(history.count == 2)
        #expect(history.count == totals.allTime.outings)
        let entries = Self.entries(of: history)
        let first = try #require(entries.first)
        #expect(first.walk?.id == early.walkID)
        #expect(first.walk?.trailIsMissing == true)
        #expect(first.distanceMeters == 2680, "its own figures, which need no trail")
        #expect(entries.last?.walk?.trailIsMissing == false)
    }

    @Test("a row whose hike has gone since the read is not drawn, and neither is a month it leaves empty")
    func onlyWhatCanBeDrawnIsDrawn() {
        let trail = Self.hike(on: Self.date(2026, 1), clock: false)
        let recording = Self.hike(on: Self.date(2026, 3))
        let hikes = [trail, recording]
        let walks = [
            Self.walk(of: trail.hikeID, on: Self.date(2026, 5)),
            Self.walk(of: UUID(), on: Self.date(2026, 8)),
        ]
        let history = Self.history(hikes: hikes, walks: walks)

        let all = history.months(drawing: [trail.hikeID, recording.hikeID])
        #expect(all == history.months)

        // The recording deleted since: its month goes with its only row.
        let withoutRecording = history.months(drawing: [trail.hikeID])
        #expect(withoutRecording.map(\.interval.start) == [Self.date(2026, 8, 1), Self.date(2026, 5, 1)])

        // Every hike gone: the walk that never had its trail is still drawn,
        // and the trail's own walk, which went with it, is not.
        let trailLess = history.months(drawing: [])
        #expect(trailLess.map(\.entries.count) == [1])
        #expect(trailLess.first?.entries.first?.walk?.trailIsMissing == true)

        let onlyHeld = Self.history(hikes: hikes, walks: [walks[0]])
        #expect(onlyHeld.months(drawing: []).isEmpty, "nothing to draw is no month, not a header over no rows")
    }
}
