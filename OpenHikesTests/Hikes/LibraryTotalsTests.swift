//
//  LibraryTotalsTests.swift
//  OpenHikesTests
//
//  What "how far you have walked" counts. Three decisions, each of which is
//  off by a factor for exactly the hiker this screen is for if it goes the
//  other way — see `LibraryTotals.swift`.
//

import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Library totals")
struct LibraryTotalsTests {
    private static let calendar: Calendar = {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return utc
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }

    private static func hike(
        on date: Date,
        meters: Double,
        id: UUID = UUID(),
        title: String = "Walk",
        climb: Double? = 100,
        highest: Double? = 1000,
        clock: Bool = true,
        clockLasting: TimeInterval = 3 * 3600,
        community: Bool = false
    ) -> LibraryHikeFacts {
        LibraryHikeFacts(
            hikeID: id,
            title: title,
            date: date,
            distanceMeters: meters,
            climbMeters: climb,
            highestMeters: highest,
            movingSeconds: clock ? 3600 : nil,
            clock: clock ? DateInterval(start: date, duration: clockLasting) : nil,
            isFromCommunity: community
        )
    }

    /// One walk's facts, which walked what it covered: it never turned back.
    /// `LibraryTotalsWalkDirectionTests` has the walks that did.
    private static func walk(
        of hikeID: UUID,
        on date: Date,
        covered: Double,
        climb: Double = 0,
        highest: Double? = nil,
        lasting: TimeInterval = 1800,
        recordingsOwn: Bool = false,
        trailChanged: Bool = false
    ) -> LibraryWalkFacts {
        LibraryWalkFacts(
            hikeID: hikeID,
            startedAt: date,
            endedAt: date.addingTimeInterval(lasting),
            coveredMeters: covered,
            walkedMeters: covered,
            activeSeconds: lasting,
            climbMeters: climb,
            highestMeters: highest,
            isRecordingsOwn: recordingsOwn,
            trailHasChanged: trailChanged
        )
    }

    /// Summed on the last day of 2026, by which every outing here has been
    /// walked: one dated after the moment is in no figure
    /// (`LibraryTotalsAsOfTests`).
    private static func totals(_ hikes: [LibraryHikeFacts], _ walks: [LibraryWalkFacts] = []) -> LibraryTotals {
        LibraryTotals(hikes: hikes, walks: walks, asOf: date(2026, 12, 31), calendar: calendar)
    }

    // MARK: What counts as walked

    @Test("a hike with a clock is walked, one without is not")
    func onlyClockedHikesCount() {
        let totals = Self.totals([
            Self.hike(on: Self.date(2026, 5), meters: 10_000),
            Self.hike(on: Self.date(2026, 6), meters: 25_000, clock: false),
        ])
        #expect(totals.allTime.distanceMeters == 10_000)
        #expect(totals.allTime.outings == 1)
    }

    /// Saved from the community and never walked: in the library, not walked.
    @Test("a hike saved from the community is not walked, even with a clock")
    func communityImportsDoNotCount() {
        let totals = Self.totals([Self.hike(on: Self.date(2026, 5), meters: 12_000, community: true)])
        #expect(totals.allTime.outings == 0)
    }

    // MARK: Walks, not trails

    /// A trail walked six times is six walks and one hike — summing the hike
    /// would be off by six.
    @Test("each walk along a saved trail counts what it covered")
    func walksCountTheirCoverage() {
        let trail = UUID()
        let hikes = [Self.hike(on: Self.date(2025, 1), meters: 8000, id: trail, climb: 400, clock: false)]
        let walks = (1...6).map { month in
            Self.walk(of: trail, on: Self.date(2026, month), covered: 4000, climb: 200)
        }
        let totals = Self.totals(hikes, walks)

        #expect(totals.thisYear.distanceMeters == 24_000)
        #expect(totals.thisYear.outings == 6)
        #expect(totals.thisYear.trails == 1)
        #expect(totals.thisYear.climbMeters == 1200, "each walk's own climb, six times")
    }

    /// A recording writes a walk of itself; counting both would count the
    /// recording twice.
    @Test("a recording's own walk is not counted a second time")
    func recordingsOwnWalkIsSkipped() {
        let recorded = UUID()
        let totals = Self.totals(
            [Self.hike(on: Self.date(2026, 3), meters: 9000, id: recorded)],
            [Self.walk(of: recorded, on: Self.date(2026, 3), covered: 9000, recordingsOwn: true)]
        )
        #expect(totals.allTime.distanceMeters == 9000)
        #expect(totals.allTime.outings == 1)
    }

    /// Following and recording run side by side, so one afternoon can leave
    /// both a recording and a walk along the trail it followed.
    @Test("a walk followed during a recording is not counted a second time")
    func walkDuringRecordingIsSkipped() {
        let trail = UUID()
        let afternoon = Self.date(2026, 7).addingTimeInterval(13 * 3600)
        let totals = Self.totals(
            [
                Self.hike(on: Self.date(2025, 1), meters: 8000, id: trail, clock: false),
                Self.hike(on: afternoon, meters: 11_000),
            ],
            [
                Self.walk(of: trail, on: afternoon.addingTimeInterval(1200), covered: 6000),
                Self.walk(of: trail, on: afternoon.addingTimeInterval(-86_400), covered: 8000),
            ]
        )
        #expect(totals.allTime.distanceMeters == 19_000, "the recording, and the walk of the day before")
        #expect(totals.allTime.outings == 2)
    }

    // MARK: A recording over part of a walk

    /// The four-hour, ten-kilometre walk of issue #696, with a recording of
    /// the given clock laid over it.
    private static func afternoon(
        recordingAt offset: TimeInterval,
        lasting: TimeInterval,
        meters: Double = 500
    ) -> LibraryTotals {
        let trail = UUID()
        let start = date(2026, 7).addingTimeInterval(12 * 3600)
        return totals(
            [
                hike(on: date(2025, 1), meters: 10_000, id: trail, climb: 800, clock: false),
                hike(on: start.addingTimeInterval(offset), meters: meters, clockLasting: lasting),
            ],
            [walk(of: trail, on: start, covered: 10_000, climb: 800, lasting: 4 * 3600)]
        )
    }

    /// A ten-minute recording used to erase the whole ten kilometres.
    @Test("a short recording inside a walk takes out only its own minutes")
    func interiorOverlapKeepsTheRest() {
        let totals = Self.afternoon(recordingAt: 3600, lasting: 600)
        let walkShare = 230.0 / 240
        #expect(
            totals.allTime.distanceMeters.isApproximatelyEqual(to: 500 + 10_000 * walkShare, absoluteTolerance: 1e-6)
        )
        #expect(totals.allTime.climbMeters.isApproximatelyEqual(to: 100 + 800 * walkShare, absoluteTolerance: 1e-6))
        #expect(
            totals.allTime.movingSeconds.isApproximatelyEqual(to: 3600 + 4 * 3600 * walkShare, absoluteTolerance: 1e-6)
        )
        #expect(totals.allTime.outings == 2)
    }

    @Test("a recording over either end of a walk takes out only the overlap", arguments: [-1800.0, 3.5 * 3600])
    func endOverlapKeepsTheRest(offset: TimeInterval) {
        // An hour's recording, half of it over the walk.
        let totals = Self.afternoon(recordingAt: offset, lasting: 3600)
        #expect(totals.allTime.distanceMeters.isApproximatelyEqual(to: 500 + 10_000 * 3.5 / 4, absoluteTolerance: 1e-6))
    }

    @Test("a recording that misses the walk leaves all of it")
    func disjointRecordingLeavesTheWalk() {
        let totals = Self.afternoon(recordingAt: 5 * 3600, lasting: 3600)
        #expect(totals.allTime.distanceMeters == 10_500)
        #expect(totals.allTime.outings == 2)
    }

    /// Recorded start to finish: the walk is that afternoon's second copy.
    @Test("a recording covering the whole walk leaves the walk out")
    func fullOverlapDropsTheWalk() {
        let totals = Self.afternoon(recordingAt: -600, lasting: 5 * 3600, meters: 10_400)
        #expect(totals.allTime.distanceMeters == 10_400)
        #expect(totals.allTime.outings == 1)
    }

    /// Two recordings over the same minutes take them out once.
    @Test("overlapping recordings are merged before they take time out")
    func overlappingClocksAreMerged() {
        let trail = UUID()
        let start = Self.date(2026, 7).addingTimeInterval(12 * 3600)
        let totals = Self.totals(
            [
                Self.hike(on: Self.date(2025, 1), meters: 10_000, id: trail, clock: false),
                Self.hike(on: start, meters: 0, clockLasting: 3600),
                Self.hike(on: start.addingTimeInterval(1800), meters: 0, clockLasting: 3600),
            ],
            [Self.walk(of: trail, on: start, covered: 10_000, lasting: 4 * 3600)]
        )
        #expect(totals.allTime.distanceMeters.isApproximatelyEqual(to: 10_000 * 2.5 / 4, absoluteTolerance: 1e-6))
    }

    @Test("a trail saved from the community and walked counts its walk")
    func walkedCommunityTrailCounts() {
        let saved = UUID()
        let totals = Self.totals(
            [Self.hike(on: Self.date(2024, 1), meters: 5000, id: saved, community: true)],
            [Self.walk(of: saved, on: Self.date(2026, 8), covered: 5000)]
        )
        #expect(totals.thisYear.distanceMeters == 5000)
    }

    // MARK: Which year

    @Test("this year, last year and all time are separate sums, by the walk's own date")
    func yearsAreTheWalksOwn() {
        let totals = Self.totals([
            Self.hike(on: Self.date(2026, 2), meters: 1000),
            Self.hike(on: Self.date(2025, 2), meters: 2000),
            Self.hike(on: Self.date(2019, 7), meters: 4000),
        ])
        #expect(totals.thisYear.distanceMeters == 1000)
        #expect(totals.lastYear.distanceMeters == 2000)
        #expect(totals.allTime.distanceMeters == 7000)
    }

    @Test("months are summed into their own bar")
    func monthsAreSummed() {
        let totals = Self.totals([
            Self.hike(on: Self.date(2026, 3, 1), meters: 1000),
            Self.hike(on: Self.date(2026, 3, 20), meters: 500),
            Self.hike(on: Self.date(2025, 12), meters: 700),
        ])
        #expect(totals.monthsThisYear[2].distanceMeters == 1500)
        #expect(totals.monthsThisYear.reduce(0) { $0 + $1.distanceMeters } == 1500)
        #expect(totals.monthsLastYear[11].distanceMeters == 700)
    }

    // MARK: A trail redrawn since

    /// A drawn trail climbing a thousand metres to 1,600, as *Edit Route*
    /// left it.
    private static func redrawnTrail(_ id: UUID) -> LibraryHikeFacts {
        hike(on: date(2025, 1), meters: 8000, id: id, title: "Redrawn", climb: 1000, highest: 1600, clock: false)
    }

    /// *Edit Route* keeps a trail's walks and replaces the line they were
    /// along, so the trail's climb and highest point now describe a route
    /// nobody walked (#912).
    @Test("a walk along a trail redrawn since keeps its outing, distance and time, and adds no climb")
    func redrawnTrailWithholdsTheClimb() {
        let trail = UUID()
        let totals = Self.totals(
            [Self.redrawnTrail(trail)],
            [Self.walk(of: trail, on: Self.date(2026, 5), covered: 8000, highest: 1600, trailChanged: true)]
        )

        #expect(totals.allTime.outings == 1)
        #expect(totals.allTime.distanceMeters == 8000)
        #expect(totals.allTime.movingSeconds == 1800)
        #expect(totals.allTime.climbMeters == 0)
        #expect(totals.allTime.outingsWithoutClimb == 1)
        #expect(totals.longest?.title == "Redrawn", "how far it went is still known")
        #expect(totals.highest == nil)
        #expect(totals.steepest == nil)
    }

    /// The walks along the line the trail draws now still climb it, and still
    /// make it a record.
    @Test("a walk along the trail as it is now still climbs it, beside one that does not")
    func onlyTheRedrawnWalkLosesItsClimb() {
        let trail = UUID()
        let totals = Self.totals(
            [Self.redrawnTrail(trail)],
            [
                Self.walk(of: trail, on: Self.date(2026, 5), covered: 8000, trailChanged: true),
                Self.walk(of: trail, on: Self.date(2026, 6), covered: 4000, climb: 500, highest: 1300),
            ]
        )

        #expect(totals.allTime.outings == 2)
        #expect(totals.allTime.distanceMeters == 12_000)
        #expect(totals.allTime.climbMeters == 500, "what the walk along the new line climbed, once")
        #expect(totals.allTime.outingsWithoutClimb == 1)
        #expect(totals.longest?.distanceMeters == 8000)
        #expect(totals.highest?.distanceMeters == 4000)
        #expect(totals.highest?.highestMeters == 1300, "the highest its own stretches reached, not the trail's")
        #expect(totals.steepest?.distanceMeters == 4000)
    }

    // MARK: Records

    @Test("the records are chosen among walked hikes")
    func recordsAreWalkedHikes() {
        let totals = Self.totals([
            Self.hike(on: Self.date(2026, 1), meters: 30_000, title: "Long", climb: 600, highest: 1500),
            Self.hike(on: Self.date(2026, 2), meters: 10_000, title: "High", climb: 900, highest: 2900),
            Self.hike(on: Self.date(2026, 3), meters: 3000, title: "Steep", climb: 1000, highest: 2000),
            Self.hike(
                on: Self.date(2026, 4), meters: 90_000, title: "Unwalked", climb: 5000, highest: 4000, clock: false
            ),
        ])
        #expect(totals.longest?.title == "Long")
        #expect(totals.highest?.title == "High")
        #expect(totals.steepest?.title == "Steep")
    }

    /// A record is how far one outing went, not how long the trail it was on
    /// is.
    @Test("a trail walked part of the way is a record of the part")
    func recordsAreOutings() {
        let trail = UUID()
        let totals = Self.totals(
            [
                Self.hike(on: Self.date(2025, 1), meters: 30_000, id: trail, title: "Trail", clock: false),
                Self.hike(on: Self.date(2026, 2), meters: 10_000, title: "Recorded"),
            ],
            [Self.walk(of: trail, on: Self.date(2026, 3), covered: 2000)]
        )
        #expect(totals.longest?.title == "Recorded")
        #expect(totals.longest?.distanceMeters == 10_000)
    }

    /// A few hundred steep metres is a driveway, not a record.
    @Test("a very short hike is never the steepest")
    func steepestNeedsLength() {
        let totals = Self.totals([
            Self.hike(on: Self.date(2026, 1), meters: 300, title: "Ramp", climb: 150),
            Self.hike(on: Self.date(2026, 2), meters: 5000, title: "Climb", climb: 800),
        ])
        #expect(totals.steepest?.title == "Climb")
    }

    @Test("an empty library has nothing to say")
    func emptyLibrary() {
        let totals = Self.totals([])
        #expect(totals.allTime.outings == 0)
        #expect(totals.longest == nil)
        #expect(totals.monthsThisYear.map(\.distanceMeters) == Array(repeating: 0, count: 12))
    }
}
