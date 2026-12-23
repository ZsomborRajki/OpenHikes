//
//  LibraryTotals.swift
//  OpenHikes
//
//  How far the hiker has walked: this year, last year and all time, with the
//  months and the records. *History* and Siri read the same outings
//  (``LibraryTotals/outings(hikes:walks:asOf:)``). What counts was settled by
//  the owner, and is pinned by `LibraryTotalsTests`:
//
//  - **A hike with a clock counts once**: a recording, or a GPX with times,
//    whoever walked it. A trail saved from the community does not, nor does a
//    line with no clock. A recording whose line *Edit Route* left without
//    stamps counts by the clock its own walk keeps.
//  - **A walk along a saved trail is its own outing**, by what it covered. The
//    ``TrailWalkEndReason/recorded`` walk a recording writes of itself is left
//    out, because the recording already counted.
//  - **An outing is placed by when it was walked**: a hike's first stamp, a
//    walk's start. Never by a hike's `date`, which can be days off.
//  - **Nothing counts before it has begun.** A file can carry stamps that lie
//    ahead, so every figure is cut at one moment, and last year so far at the
//    same moment a year earlier.
//

import Algorithms
import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftData

/// One walk the hiker actually made: a clocked hike, or one walk along a
/// saved trail.
nonisolated struct LibraryOuting: Equatable, Sendable {
    let hikeID: UUID
    /// What places it in a year and a month: a hike's first stamp, or a walk's
    /// start.
    let date: Date
    /// For a walk, the ground covered: a stretch walked there and back counts
    /// once.
    let distanceMeters: Double
    /// A walk's stretches once per way they were walked, as its climb counts
    /// them.
    let walkedMeters: Double
    /// `nil` for a walk along a line that has been redrawn since.
    let climbMeters: Double?
    /// For a walk, the highest on the stretches it covered. `nil` where no
    /// height is known there, or the line has been redrawn since.
    let highestMeters: Double?
    let movingSeconds: TimeInterval
    /// One walk along a saved trail, rather than a clocked hike.
    let isWalk: Bool
    /// ``LibraryWalkFacts/walkID``; `nil` for a clocked hike.
    var walkID: UUID?
}

/// An outing as the records are chosen from it. A record is one outing, not one
/// trail: two kilometres along a trail of thirty are a two-kilometre record, as
/// high as their own stretches reach.
nonisolated struct LibraryRecordCandidate: Equatable, Sendable {
    let hikeID: UUID
    let title: String
    let distanceMeters: Double
    let walkedMeters: Double
    let climbMeters: Double?
    let highestMeters: Double?

    /// What *Steepest* is chosen by. Over ``distanceMeters``, which counts a
    /// stretch walked both ways once, up a hill and back would read twice as
    /// steep.
    var gradient: Double {
        guard walkedMeters > 0 else { return 0 }
        return (climbMeters ?? 0) / walkedMeters
    }
}

/// One hike as the sweep read it.
nonisolated struct LibraryHikeFacts: Equatable, Sendable {
    let hikeID: UUID
    let title: String
    let distanceMeters: Double
    let climbMeters: Double?
    let highestMeters: Double?
    let movingSeconds: TimeInterval?
    /// First stamp to last, or the clock its recording's own walk keeps. The
    /// row's `date` is left out on purpose, because it places nothing.
    let clock: DateInterval?
    let isFromCommunity: Bool
    /// Where the line lay over ``clock``. `nil`, where that is not known,
    /// counts as anywhere.
    var footprint: LibraryFootprint?
}

/// One walk along a saved trail, as the sweep read it.
nonisolated struct LibraryWalkFacts: Equatable, Sendable {
    let hikeID: UUID
    let startedAt: Date
    let endedAt: Date
    let coveredMeters: Double
    /// ``TrailWalkCoverage/walkedMeters``, the length ``climbMeters`` climbs.
    let walkedMeters: Double
    let activeSeconds: TimeInterval
    /// Read along the line the trail draws now. 0 when that has no heights, or
    /// when ``trailHasChanged``.
    let climbMeters: Double
    /// Read as ``climbMeters`` is; `nil` when there is no height to read.
    var highestMeters: Double?
    let isRecordingsOwn: Bool
    /// The trail's line is not the one the walk was measured along
    /// (``HikeWalk/routeRevision``). Its stretches are metres along that other
    /// line, so the walk keeps its distance and its time, adds no climb, and is
    /// never the highest or the steepest. `false` when the sweep does not hold
    /// the trail.
    let trailHasChanged: Bool
    /// Where its stretches lie. `nil`, where that is not known, counts as
    /// anywhere.
    var footprint: LibraryFootprint?
    /// ``HikeWalk/id``; `nil` for facts that were not read from a row.
    var walkID: UUID?
    /// From 0 to 1, by the trail's length at the time. Read by *History*'s rows
    /// and by no figure.
    var coveredFraction = 0.0
}

nonisolated struct LibraryTotals: Equatable, Sendable {
    /// The figures a period is summed into.
    struct Figures: Equatable, Sendable {
        var distanceMeters = 0.0
        /// Leaves out the outings counted in ``outingsWithoutClimb``.
        var climbMeters = 0.0
        var movingSeconds: TimeInterval = 0
        /// Outings, not hikes: a trail walked twice is two.
        var outings = 0
        /// Distinct trails among them.
        var trails = 0
        /// Outings whose climb is not in ``climbMeters``: walks along a trail
        /// that has been redrawn since.
        var outingsWithoutClimb = 0

        init(_ outings: some Sequence<LibraryOuting>) {
            var trailIDs = Set<UUID>()
            for outing in outings {
                distanceMeters += outing.distanceMeters
                if let climb = outing.climbMeters {
                    climbMeters += climb
                } else {
                    outingsWithoutClimb += 1
                }
                movingSeconds += outing.movingSeconds
                self.outings += 1
                trailIDs.insert(outing.hikeID)
            }
            trails = trailIDs.count
        }
    }

    /// One month of the hiker's calendar. A Hebrew leap year has thirteen, and
    /// a Chinese one repeats a month's number, so a month is its number and
    /// whether it is the repeat.
    struct Month: Hashable, Comparable, Sendable {
        let number: Int
        let isLeap: Bool

        /// Never a name, which a locale can change or abbreviate.
        var chartKey: String { "\(number)-\(isLeap)" }

        static func < (lhs: Self, rhs: Self) -> Bool {
            (lhs.number, lhs.isLeap ? 1 : 0) < (rhs.number, rhs.isLeap ? 1 : 0)
        }
    }

    /// How far was walked in one month of a year.
    struct MonthDistance: Equatable, Sendable {
        let month: Month
        /// What names it: one number can be two months, as a Hebrew year's 7 is
        /// Adar, or Adar II in a leap year.
        let interval: DateInterval
        var distanceMeters: Double
    }

    /// One column of the chart: a month, and what was walked in it in each of
    /// the two years that has it.
    struct MonthColumn: Equatable, Sendable {
        let month: Month
        let thisYear: MonthDistance?
        let lastYear: MonthDistance?
    }

    let year: Int
    let previousYear: Int
    /// The calendar and zone that defined the intervals also name them.
    let calendar: Calendar
    /// So far: up to the moment the figures are summed at.
    let thisYear: Figures
    let lastYear: Figures
    /// Last year up to this day, one calendar year before the moment the
    /// figures are summed at: what ``thisYear`` is fairly held against.
    let lastYearByNow: Figures
    let allTime: Figures
    /// Every month the year has, whether or not anything was walked in it.
    let monthsThisYear: [MonthDistance]
    let monthsLastYear: [MonthDistance]
    /// Every month either year has, in order: a common Hebrew year has no Adar
    /// I to stand beside a leap year's. Laid out once, because the chart's
    /// readout looks a column up for every month a finger passes over.
    let monthColumns: [MonthColumn]
    let longest: LibraryRecordCandidate?
    let highest: LibraryRecordCandidate?
    let steepest: LibraryRecordCandidate?

    /// How long an outing has to be before its gradient is a record, and not a
    /// few hundred steep metres of a driveway.
    static let steepestMinimumMeters = 1000.0

    init(
        hikes: [LibraryHikeFacts],
        walks: [LibraryWalkFacts],
        asOf date: Date,
        calendar: Calendar = .current
    ) {
        let outings = Self.outings(hikes: hikes, walks: walks, asOf: date)
        // A year number repeats across Japanese eras and Chinese cycles, so
        // last year is found from this one's start, never by its number.
        let span = calendar.dateInterval(of: .year, for: date) ?? DateInterval(start: date, duration: 0)
        let previous = calendar.dateInterval(of: .year, for: span.start.addingTimeInterval(-1))
            ?? DateInterval(start: span.start, duration: 0)
        let currentOutings = outings.filter { $0.date >= span.start && $0.date < span.end }
        let previousOutings = outings.filter { $0.date >= previous.start && $0.date < previous.end }
        self.calendar = calendar
        year = calendar.component(.year, from: date)
        previousYear = calendar.component(.year, from: previous.start)
        thisYear = Figures(currentOutings)
        lastYear = Figures(previousOutings)
        let yearAgo = calendar.date(byAdding: .year, value: -1, to: date) ?? previous.end
        let byNow = yearAgo.clamped(to: previous.start...previous.end)
        lastYearByNow = Figures(previousOutings.filter { $0.date <= byNow })
        allTime = Figures(outings)
        monthsThisYear = Self.months(of: currentOutings, in: span, calendar: calendar)
        monthsLastYear = Self.months(of: previousOutings, in: previous, calendar: calendar)
        monthColumns = Self.columns(thisYear: monthsThisYear, lastYear: monthsLastYear)

        let byID = Self.byID(hikes)
        let candidates = outings.compactMap { outing -> LibraryRecordCandidate? in
            guard let hike = byID[outing.hikeID] else { return nil }
            return LibraryRecordCandidate(
                hikeID: hike.hikeID,
                title: hike.title,
                distanceMeters: outing.distanceMeters,
                walkedMeters: outing.walkedMeters,
                climbMeters: hike.climbMeters == nil ? nil : outing.climbMeters,
                highestMeters: outing.highestMeters
            )
        }
        longest = candidates.max { $0.distanceMeters < $1.distanceMeters }
        highest = candidates.filter { $0.highestMeters != nil }
            .max { ($0.highestMeters ?? 0) < ($1.highestMeters ?? 0) }
        steepest = candidates
            .filter { $0.distanceMeters >= Self.steepestMinimumMeters && ($0.climbMeters ?? 0) > 0 }
            .max { $0.gradient < $1.gradient }
    }

    private static func columns(thisYear: [MonthDistance], lastYear: [MonthDistance]) -> [MonthColumn] {
        let months = Set(thisYear.map(\.month)).union(lastYear.map(\.month)).sorted()
        return months.map { month in
            MonthColumn(
                month: month,
                thisYear: thisYear.first { $0.month == month },
                lastYear: lastYear.first { $0.month == month }
            )
        }
    }

    /// The one spelling of the year on the screen. A date style is not a
    /// second: asked for a month with its year, Foundation writes a Chinese
    /// year 43 as "Mo11 2026", the Gregorian year it falls in. So a month is
    /// named without one (``name(of:width:locale:)``).
    var yearName: String { String(year) }

    var previousYearName: String { String(previousYear) }

    /// `false` in a hiker's first year, when the screen draws no last year at
    /// all.
    var hasLastYear: Bool { lastYear.outings > 0 }

    /// In the calendar and zone that made the months, and the reader's
    /// language. A default date style could give a Hebrew month its Gregorian
    /// name.
    func name(of month: MonthDistance, width: Date.FormatStyle.Symbol.Month, locale: Locale) -> String {
        Self.middle(of: month).formatted(dateStyle(in: locale).month(width))
    }

    private func dateStyle(in locale: Locale) -> Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    /// A day well inside the month, so that no zone's offset names it for
    /// the month on either side.
    private static func middle(of month: MonthDistance) -> Date {
        month.interval.start.addingTimeInterval(month.interval.duration / 2)
    }

    /// How far beyond the box of what a walk covered a hike's line may lie and
    /// still be on the walk's ground: GPS beside a path, and a path a little
    /// off the line drawn for it.
    static let sameGroundMarginMeters = 200.0

    /// The outings walked by `date`, one beginning at that moment included. A
    /// walk is weighed only against the clocks that had begun by then too, so
    /// what it gives up is always counted by a hike.
    static func outings(
        hikes: [LibraryHikeFacts],
        walks: [LibraryWalkFacts],
        asOf date: Date
    ) -> [LibraryOuting] {
        let begun = hikes.filter { hike in hike.clock.map { $0.start <= date } ?? true }
        return outings(hikes: begun, walks: walks).filter { $0.date <= date }
    }

    /// Every outing in the library, whenever it is dated.
    ///
    /// A counted hike whose line lay where a walk went is that afternoon's
    /// second copy, so the walk loses the share of its time that the clock
    /// covers, and is left out when the clock covers all of it. *Record
    /// Instead* leaves such a pair, and so does a file from another device. The
    /// share is an even pace's, because a walk does not keep which kilometres
    /// fell in which minutes.
    static func outings(hikes: [LibraryHikeFacts], walks: [LibraryWalkFacts]) -> [LibraryOuting] {
        let counted = hikes.compactMap { hike -> (hike: LibraryHikeFacts, clock: DateInterval)? in
            guard let clock = hike.clock, !hike.isFromCommunity else { return nil }
            return (hike, clock)
        }
        let clocks = RecordedClocks(counted.map { hike, clock in
            RecordedClocks.Clock(interval: clock, footprint: hike.footprint)
        })
        let clocked = counted.map { hike, clock in
            LibraryOuting(
                hikeID: hike.hikeID,
                date: clock.start,
                distanceMeters: hike.distanceMeters,
                walkedMeters: hike.distanceMeters,
                climbMeters: hike.climbMeters ?? 0,
                highestMeters: hike.highestMeters,
                movingSeconds: hike.movingSeconds ?? 0,
                isWalk: false
            )
        }
        let followed = walks.compactMap { walk -> LibraryOuting? in
            guard !walk.isRecordingsOwn else { return nil }
            let share = unrecordedShare(of: walk, clocks: clocks)
            guard share > 0 else { return nil }
            return LibraryOuting(
                hikeID: walk.hikeID,
                date: walk.startedAt,
                distanceMeters: walk.coveredMeters * share,
                walkedMeters: walk.walkedMeters * share,
                climbMeters: walk.trailHasChanged ? nil : walk.climbMeters * share,
                // Reached or not, whatever share of its hours a clock took.
                highestMeters: walk.trailHasChanged ? nil : walk.highestMeters,
                movingSeconds: walk.activeSeconds * share,
                isWalk: true,
                walkID: walk.walkID
            )
        }
        return clocked + followed
    }

    /// The fraction of `walk`'s time, from 0 to 1, that no clock of a hike on
    /// its ground covers.
    private static func unrecordedShare(of walk: LibraryWalkFacts, clocks: RecordedClocks) -> Double {
        let length = walk.endedAt.timeIntervalSince(walk.startedAt)
        guard length > 0 else { return 1 }
        let recorded = clocks.seconds(from: walk.startedAt, to: walk.endedAt) { clock in
            couldShareGround(clock.footprint, walk.footprint)
        }
        return max(0, 1 - recorded / length)
    }

    /// Ground that is not known counts as anywhere: a clock is kept from a walk
    /// only by knowing it lay elsewhere.
    static func couldShareGround(_ clocked: LibraryFootprint?, _ walked: LibraryFootprint?) -> Bool {
        guard let clocked, let walked else { return true }
        return clocked.meets(walked, within: sameGroundMarginMeters)
    }

    private static func byID(_ hikes: [LibraryHikeFacts]) -> [UUID: LibraryHikeFacts] {
        hikes.keyed(by: \.hikeID, resolvingConflictsWith: { _, first, _ in first })
    }

    /// Read off the calendar from the year's first day to its last, so a month
    /// nothing was walked in still has its bar.
    private static func months(
        of outings: [LibraryOuting],
        in span: DateInterval,
        calendar: Calendar
    ) -> [MonthDistance] {
        var months: [MonthDistance] = []
        var start = span.start
        while start < span.end, let interval = calendar.dateInterval(of: .month, for: start), interval.end > start {
            let month = month(of: start, in: calendar)
            months.append(MonthDistance(month: month, interval: interval, distanceMeters: 0))
            start = interval.end
        }
        for outing in outings {
            let index = months.firstIndex { outing.date >= $0.interval.start && outing.date < $0.interval.end }
            if let index {
                months[index].distanceMeters += outing.distanceMeters
            }
        }
        return months
    }

    private static func month(of date: Date, in calendar: Calendar) -> Month {
        let parts = calendar.dateComponents([.month, .isLeapMonth], from: date)
        return Month(number: parts.month ?? 0, isLeap: parts.isLeapMonth ?? false)
    }
}

// MARK: - Reading the library

nonisolated enum LibraryTotalsSweep {
    /// The two fetches the sweep makes, so that a test can make either one
    /// fail. `HikeIntentCoordinator.finishedHikes()` makes the first through
    /// here too.
    struct Reads: Sendable {
        var hikes: @Sendable (ModelContext) throws -> [Hike]
        var walks: @Sendable (ModelContext) throws -> [HikeWalk]

        static let store = Self(
            hikes: { try $0.fetch(FetchDescriptor<Hike>()) },
            walks: { try $0.fetch(FetchDescriptor<HikeWalk>()) }
        )
    }

    /// Every hike and walk in `container`, read once in a context of its own,
    /// as values, with the rows they were made from.
    ///
    /// Throws when either fetch does: a library that could not be read is not
    /// an empty one, and a walk read without its hikes loses the clocks that
    /// keep an afternoon from counting twice.
    @concurrent
    static func read(
        from container: ModelContainer,
        using reads: Reads = .store
    ) async throws -> (hikes: [LibraryHikeFacts], walks: [LibraryWalkFacts], rows: Set<PersistentIdentifier>) {
        assertOffMainThread("Summing the library walks every route, and must stay off the main thread")
        let context = ModelContext(container)
        let hikes = try reads.hikes(context)
        let walks = try reads.walks(context)
        let rows = Set(hikes.lazy.filter { !$0.isRecording }.map(\.persistentModelID))
            .union(walks.lazy.map(\.persistentModelID))
        // Hashed from the route its figures are measured from, so a route is
        // read once.
        let walkedIDs = Set(walks.map(\.hikeID))
        // Only a followed trail's route is kept. Every saved recording has a
        // walk of its own, so keeping every walked trail's would hold every
        // recording's at once.
        let followedIDs = Set(walks.filter { $0.endReason != .recorded }.map(\.hikeID))
        let keptClocks = [UUID: KeptClock](
            walks.lazy.filter { $0.endReason == .recorded }.map { ($0.hikeID, KeptClock($0)) },
            uniquingKeysWith: { first, _ in first }
        )
        var revisions: [UUID: String] = [:]
        var routes: [UUID: [RouteCoordinate]] = [:]
        let hikeFacts = hikes.compactMap { hike -> LibraryHikeFacts? in
            // A recording still being drawn is not a walk yet.
            guard !hike.isRecording else { return nil }
            let route = hike.route
            if walkedIDs.contains(hike.id), revisions[hike.id] == nil {
                revisions[hike.id] = TrailWalkRecord.routeRevision(of: route)
                if followedIDs.contains(hike.id) { routes[hike.id] = route }
            }
            let statistics = HikeRouteStatistics(distanceMeters: hike.distanceMeters, route: route)
            let walked = Walked(statistics, kept: keptClocks[hike.id])
            let isFromCommunity = hike.importedFromListingID != nil
            return LibraryHikeFacts(
                hikeID: hike.id,
                title: hike.displayTitle,
                distanceMeters: hike.distanceMeters,
                climbMeters: statistics.elevation.gainMeters,
                highestMeters: statistics.elevation.highMeters,
                movingSeconds: walked?.movingSeconds,
                clock: walked?.clock,
                isFromCommunity: isFromCommunity,
                // Only a counted clock is ever weighed against a walk.
                footprint: isFromCommunity ? nil : walked?.footprint(along: route)
            )
        }
        return (hikeFacts, walkFacts(walks, revisions: revisions, routes: routes), rows)
    }

    /// Every row ``read(from:using:)`` makes facts of. Identifiers alone, so no
    /// route is read.
    @concurrent
    static func listRows(in container: ModelContainer) async throws -> Set<PersistentIdentifier> {
        assertOffMainThread("Listing the library must stay off the main thread")
        let context = ModelContext(container)
        let hikes = try context.fetchIdentifiers(FetchDescriptor<Hike>(predicate: #Predicate { !$0.isRecording }))
        let walks = try context.fetchIdentifiers(FetchDescriptor<HikeWalk>())
        return Set(hikes).union(walks)
    }

    /// When a recording's own walk says it was walked.
    private struct KeptClock {
        let clock: DateInterval
        let activeSeconds: TimeInterval

        init(_ walk: HikeWalk) {
            clock = DateInterval(start: walk.startedAt, end: max(walk.startedAt, walk.endedAt))
            activeSeconds = walk.activeSeconds
        }
    }

    /// When a hike was walked and for how long: by its line's stamps, or, for a
    /// line an edit left without any, by its recording's own walk.
    private struct Walked {
        let clock: DateInterval
        let movingSeconds: TimeInterval?
        /// Whether the clock is the recording's walk's, and not the line's.
        private let isKept: Bool

        init?(_ statistics: HikeRouteStatistics, kept: KeptClock?) {
            if let duration = statistics.duration, let start = statistics.startDate, let end = statistics.endDate {
                clock = DateInterval(start: start, end: max(start, end))
                movingSeconds = statistics.movingDuration ?? duration
                isKept = false
            } else if let kept {
                clock = kept.clock
                movingSeconds = kept.activeSeconds
                isKept = true
            } else {
                return nil
            }
        }

        /// The ground the clock is the time of: the whole line, where no stamp
        /// says which part.
        func footprint(along route: [RouteCoordinate]) -> LibraryFootprint? {
            isKept ? LibraryFootprint(points: route.lazy.map(\.clCoordinate)) : LibraryFootprint(clockedPartOf: route)
        }
    }

    /// The *Totals* screen's figures. They are counted off the main actor too,
    /// because weighing every walk against the clocks grows with the library.
    @concurrent
    static func totals(
        from container: ModelContainer,
        asOf date: Date,
        calendar: Calendar,
        using reads: Reads = .store
    ) async throws -> ShownLibrary<LibraryTotals>.Read {
        let library = try await read(from: container, using: reads)
        assertOffMainThread("Counting the library weighs every walk against the clocks over its hours")
        let totals = LibraryTotals(hikes: library.hikes, walks: library.walks, asOf: date, calendar: calendar)
        return (totals, library.rows)
    }

    /// ``LibraryTotals/outings(hikes:walks:asOf:)`` over the library, with the
    /// hikes they were counted from, off the main actor as
    /// ``totals(from:asOf:calendar:using:)`` is.
    @concurrent
    static func outings(
        from container: ModelContainer,
        asOf date: Date,
        using reads: Reads = .store
    ) async throws -> (hikes: [LibraryHikeFacts], outings: [LibraryOuting]) {
        let library = try await read(from: container, using: reads)
        assertOffMainThread("Counting the library weighs every walk against the clocks over its hours")
        return (library.hikes, LibraryTotals.outings(hikes: library.hikes, walks: library.walks, asOf: date))
    }

    /// A trail's profile is built once, and never for a recording's own walk,
    /// which no figure reads: most hikes have one, and few have been followed.
    private static func walkFacts(
        _ walks: [HikeWalk],
        revisions: [UUID: String],
        routes: [UUID: [RouteCoordinate]]
    ) -> [LibraryWalkFacts] {
        var lines: [UUID: (profile: RouteProfile, loneFixes: Set<Int>)] = [:]
        return walks.map { walk in
            let coverage = walk.coverage
            let isRecordingsOwn = walk.endReason == .recorded
            let trailHasChanged = revisions[walk.hikeID].map { !walk.isAlong(revision: $0) } ?? false
            var climb = 0.0
            var highest: Double?
            var footprint: LibraryFootprint?
            if !isRecordingsOwn, !trailHasChanged, let route = routes[walk.hikeID] {
                let line = lines[walk.hikeID] ?? {
                    let profile = RouteProfile(route: route)
                    return (profile, Set(profile.trailRuns.loneFixes))
                }()
                lines[walk.hikeID] = line
                let ranges = coverage.ranges
                climb = line.profile.climb(walking: coverage)?.gainMeters ?? 0
                highest = Self.highestMeters(of: route, along: line.profile, skipping: line.loneFixes, over: ranges)
                footprint = LibraryFootprint(of: ranges, along: line.profile)
            }
            return LibraryWalkFacts(
                hikeID: walk.hikeID,
                startedAt: walk.startedAt,
                endedAt: walk.endedAt,
                coveredMeters: coverage.coveredMeters,
                walkedMeters: coverage.walkedMeters,
                activeSeconds: walk.activeSeconds,
                climbMeters: climb,
                highestMeters: highest,
                isRecordingsOwn: isRecordingsOwn,
                trailHasChanged: trailHasChanged,
                footprint: footprint,
                walkID: walk.id,
                coveredFraction: walk.coveredFraction
            )
        }
    }

    /// The highest height on `stretches`; `nil` when no point on them has one.
    ///
    /// A record is a height the walk passed, so only a point's height counts,
    /// never one between two, and only the points of the line
    /// ``RouteProfile/stretches(covering:)`` draws for the walk. At a pause,
    /// the point the line stopped on and the one it resumed on stand at one
    /// distance: a stretch that ends there reached the first of them, one that
    /// begins there the second. Taking both would put the walk at the height
    /// its trail resumed at, a drive away.
    ///
    /// The matcher puts a fix at the very start of a resumed piece one step of
    /// a `Double` past the join
    /// (``RouteProfile/nearestPoint(to:near:heading:headingOverridesReference:scope:)``).
    /// So a stretch that begins one step past a point began on it.
    ///
    /// `loneFixes` have a pause on every side (``TrailRuns/loneFixes``). The
    /// matcher matches nothing to one, so no stretch reached its height.
    private static func highestMeters(
        of route: [RouteCoordinate],
        along profile: RouteProfile,
        skipping loneFixes: Set<Int>,
        over stretches: [ClosedRange<Double>]
    ) -> Double? {
        // One distance a route point, in the route's order.
        let distances = profile.distances
        var highest: Double?
        for stretch in stretches {
            // A stretch stored on a longer axis stops where the line does.
            let end = min(stretch.upperBound, profile.totalDistanceMeters)
            let past = distances.partitioningIndex { $0 > stretch.lowerBound }
            let startsOnPoint = past > 0
                && (distances[past - 1] == stretch.lowerBound || distances[past - 1].nextUp == stretch.lowerBound)
            let first = startsOnPoint ? past - 1 : past
            let reached = distances.partitioningIndex { $0 >= end }
            let last = reached < distances.count && distances[reached] == end ? reached : reached - 1
            guard first <= last else { continue }
            for index in first...last where !loneFixes.contains(index) {
                if let height = route[index].elevation, height.isFinite {
                    highest = max(highest ?? height, height)
                }
            }
        }
        return highest
    }
}
