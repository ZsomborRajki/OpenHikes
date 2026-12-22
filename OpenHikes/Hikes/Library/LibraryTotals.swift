//
//  LibraryTotals.swift
//  OpenHikes
//
//  How far the hiker has walked: this year, last year and all time, summed
//  across the library — the payoff for having recorded every walk.
//
//  ## What counts, which is three decisions rather than a default
//
//  Settled by the owner, and pinned by `LibraryTotalsTests`:
//
//  - **A hike counts as walked when it carries a clock** — a recording, or a
//    GPX with timestamps. There is no column that says "recorded by me", so a
//    timed file from a friend counts too, and the screen says so. A trail
//    saved from the community, and a drawn or planned line with no clock, is
//    in the library without having been walked, and counts once it is.
//    A recording keeps its clock when its line loses it: *Edit Route* takes
//    the stamps off a line it turns round or begins elsewhere, and the walk
//    the recording wrote of itself still says when it was walked and for
//    how long. So such a recording counts by that walk's clock, once, as
//    the hike it is, over the ground of its whole line (#2032).
//  - **A walk along a saved trail is its own outing**, measured by what it
//    covered, not by the trail's length: a trail walked six times is six
//    walks and one `Hike`, and summing `Hike.distanceMeters` would be off by
//    six for exactly the hikers this is for. The ``TrailWalkEndReason/recorded``
//    walk a recording writes of itself is left out — the recording already
//    counted, and counting its walk would count it twice.
//  - **The year is the walk's own**: a clocked hike is placed by its first
//    stamp, read off its line, and a walk by when it started. Never by a
//    hike's `date`: a lone GPX track was dated by the time in the file's
//    metadata, which can lie hours or days off its stamps, and a row saved
//    that way keeps it (#1709). A clockless hike's `date`, often the day it
//    was saved, never places anything in a year, because a clockless hike
//    never counts.
//
//  A followed walk's climb is its own: each stretch it covered, climbed the
//  way it was walked — ``RouteProfile/climb(walking:)``, the share card's
//  figure. The trail's climb in proportion to what was covered gave a walk
//  down a trail the trail's ascent, and a walk over its flat half half of
//  it, and made an all-downhill walk the library's steepest (#1039). A
//  stretch walked there and back climbs both ways, as on the card, while
//  its distance is the ground covered, once. So *Steepest* spreads a walk's
//  climb over the length it walked, each stretch once per way it went —
//  ``TrailWalkCoverage/walkedMeters``, which is what a recording's distance
//  already is — and not over that distance, over which up a hill and back
//  down it would read twice as steep as it was, and could take the record
//  from a steeper recording.
//
//  On the phone a walk and a recording never run together — the record button
//  offers to end a walk under way before it records (`RecordingEntry`) — but
//  one afternoon can still leave a walk along a trail and a clocked hike over
//  the same time. *Record Instead* ends a walk that left its trail and begins
//  the recording with what the walk covered, clocked over the very time the
//  walk's History row spans (`TrailWalkSession+OffTrail.swift`). And any
//  clocked hike can overlap a walk: a GPX with timestamps from the same
//  afternoon, a hike the watch or another device recorded during the walk,
//  or rows saved by a build that let a recording start beside a walk.
//  A counted hike whose line lay where the walk went (``LibraryFootprint``)
//  is that afternoon's second copy, and whatever part of the walk's time its
//  clock also covers is left out: the hike is the whole of it, the walk only
//  the stretch that lay on the trail. So is one whose line, or the walk's,
//  is not known, since a clock is kept from a walk only by knowing it lay
//  elsewhere: a walk along a line its trail has been redrawn from since
//  loses the time of every clock over it, as every walk once did. One that
//  lay somewhere else only shares the hours — a friend's file from another
//  trail — and takes nothing from the walk. Each side is the ground of the
//  hours weighed: the stretches the walk covered, along the line it was
//  walked on, and the hike's line from its first stamp to its last. The
//  rest of the walk still counts, in proportion to the time left over — a
//  ten-minute recording in the middle of a four-hour walk takes ten minutes
//  out of it, not the four hours. A walk kept only by a figure for the whole
//  of it cannot say which kilometres fell in which minutes, so the
//  proportion is an even pace's; a walk wholly inside the clock of a counted
//  hike on its ground is left out entirely.
//
//  A record is one outing, not one trail: the longest is the furthest anyone
//  walked in one go, so a thirty-kilometre trail walked for two is a
//  two-kilometre record, and the highest is the highest a walk's own
//  stretches reached, so two kilometres along the foot of a trail are not
//  its summit (#1720). A walk is credited with the heights of the points on
//  its stretches and none between two of them, as its climb is, so one
//  whose stretches hold no height is never the highest.
//
//  Both figures a walk takes from its trail — the climb and the highest point
//  along its stretches — are read off the line the trail draws now, and
//  the stretches are metres along the line the walk was walked on. *Edit
//  Route* keeps the walks along a drawn trail as history and redraws the
//  line under them, here or on the other device, and nothing kept the
//  heights of the line they were walked along: that would be more mirrored
//  columns on ``HikeWalk`` for a figure only that walk asks for. So a
//  walk whose ``HikeWalk/routeRevision`` is not the route's, or that names
//  no line at all, still counts as an outing, with the distance and the time
//  it measured itself, but adds no climb and is never the highest or the
//  steepest; it can still be the longest (#912). The screen says so whenever
//  one is left out, and ``WalkSummaryView`` will not draw or climb such a
//  walk's stretches for the same reason.
//
//  ## Walked by now
//
//  Every figure is summed as of a moment — the screen opening, Siri being
//  asked — and an outing that begins after it is in none of them (#1703).
//  A timed GPX can carry stamps that lie ahead, from a clock set wrong or a
//  plan exported with the times it expects, and it has not been walked
//  yet. Counted, it was in this year so far, which is held against last
//  year by this day, and put the year ahead on a walk nobody had made. So
//  this year is cut at the moment as last year is cut a year before it, an
//  outing at the moment counting on both sides, and all time, the months
//  and the records are cut there too. Siri's answers read the same outings
//  (``outings(hikes:walks:asOf:)``). An outing begins where the year places
//  it, at its first stamp, so a file whose metadata says this morning and
//  whose stamps say tonight waits for tonight, and one the other way round
//  counts now. And only a hike counted by the moment is weighed against a
//  walk: the time a walk gives up to a clock is then always counted, once,
//  by the hike that had it.
//
//  ## The months are the hiker's calendar's
//
//  The year is the one the hiker's own calendar is in — the screen is
//  headed with it — and so are its months, rather than a Gregorian January
//  to December under, say, a Hebrew year's heading. A year is then not
//  always twelve months: a Hebrew leap year has thirteen (Foundation numbers
//  Adar I as 6, and a common year skips it, so Elul is 13 in both), every
//  Ethiopic and Coptic year has thirteen, and a Chinese leap year repeats a
//  month under the same number. So a year's months are read off the
//  calendar, one after another from the year's first day to its last, and a
//  month is its number plus whether it is that repeat. Every outing a year
//  counts is in one of its bars (#1079), and this year is laid beside last
//  year month for month, a month only one of them has standing alone.
//  Year limits come from an actual date, since year numbers repeat across
//  eras and Chinese cycles. The same half-open intervals choose the year's
//  outings and its months, so an outing at a boundary counts exactly once.
//
//  ## Where it is worked out
//
//  Not in a body. Every route in the library is walked once, off the main
//  actor, in a context of its own — the shape ``HikeListMetrics`` takes — and
//  what comes back is values: ``LibraryOuting``s, arithmetic over which is
//  ordinary to assert. The counting stays off the main actor too, and comes
//  back finished (``LibraryTotalsSweep/totals(from:asOf:calendar:using:)``):
//  it weighs each walk against the clocks of the counted hikes over its
//  hours, which an index sorted by start finds (``RecordedClocks``) without
//  a scan of every clock for each walk, a scan that grew with the square of
//  the library (#1118).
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
    /// When it began, which places it in a day, a month and a year, and is
    /// what it is cut by at now: a clocked hike's first stamp, never its
    /// saved `date`, and a walk's start — see the file header.
    let date: Date
    /// How far the outing went, which the distance totals add up and
    /// *Longest* is chosen by: a clocked hike's distance, and the ground a
    /// walk covered, where a stretch walked there and back counts once.
    let distanceMeters: Double
    /// The length walked, which *Steepest* spreads ``climbMeters`` over: a
    /// clocked hike's distance again, and a walk's stretches once per way it
    /// walked them, since its climb counts both ways — see the file header.
    let walkedMeters: Double
    /// `nil` for a walk along a line its trail has been redrawn from since,
    /// whose climb nothing kept.
    let climbMeters: Double?
    /// The highest it reached, which *Highest* is chosen by: a clocked hike's
    /// highest point, and the highest on the stretches a walk covered, never
    /// its trail's. `nil` where that is not known: no height there, or a walk
    /// along a line its trail has been redrawn from since.
    let highestMeters: Double?
    let movingSeconds: TimeInterval
    /// One walk along a saved trail rather than a clocked hike: the trail is
    /// what it is called, and its time is its own ``movingSeconds`` rather
    /// than any clock the trail carries.
    let isWalk: Bool
    /// Which walk, for a list that opens it (``LibraryHistory``); `nil` for
    /// a clocked hike, and for a walk the sweep did not read from a row.
    var walkID: UUID?
}

/// A hike that was walked, with the figures its records are chosen by.
nonisolated struct LibraryRecordCandidate: Equatable, Sendable {
    let hikeID: UUID
    let title: String
    let distanceMeters: Double
    /// The outing's ``LibraryOuting/walkedMeters``.
    let walkedMeters: Double
    let climbMeters: Double?
    /// The outing's ``LibraryOuting/highestMeters``.
    let highestMeters: Double?

    /// What *Steepest* is chosen by: the climb over the length walked, not
    /// over ``distanceMeters``, where a walk counts a stretch walked there
    /// and back once.
    var gradient: Double {
        guard walkedMeters > 0 else { return 0 }
        return (climbMeters ?? 0) / walkedMeters
    }
}

/// One hike as the sweep read it — everything the counting rules ask of it.
nonisolated struct LibraryHikeFacts: Equatable, Sendable {
    let hikeID: UUID
    let title: String
    /// The row's own date, which a counted hike is not placed by: its
    /// ``clock`` begins where it was walked — see the file header.
    let date: Date
    let distanceMeters: Double
    let climbMeters: Double?
    let highestMeters: Double?
    let movingSeconds: TimeInterval?
    /// First stamp to last, or, for a recording whose line has lost its
    /// stamps to an edit, the clock its own walk keeps; `nil` for a hike
    /// with no clock.
    let clock: DateInterval?
    let isFromCommunity: Bool
    /// Where its line lay over its clock, from its first stamped point to its
    /// last, or the whole of a line whose clock its recording's walk keeps;
    /// `nil`, which counts as anywhere — see the file header — for a hike
    /// with no clock, a copy saved from the community, which is never
    /// weighed, and one whose line says nowhere.
    var footprint: LibraryFootprint?

    var hasClock: Bool { clock != nil }
}

/// One walk along a saved trail, as the sweep read it.
nonisolated struct LibraryWalkFacts: Equatable, Sendable {
    let hikeID: UUID
    let startedAt: Date
    let endedAt: Date
    let coveredMeters: Double
    /// Each stretch once per way it was walked —
    /// ``TrailWalkCoverage/walkedMeters``, the length ``climbMeters`` climbs.
    let walkedMeters: Double
    let activeSeconds: TimeInterval
    /// What the walk itself climbed: each stretch it covered, the way it was
    /// walked, along the line the trail draws now. 0 when that line has no
    /// heights, and not read when ``trailHasChanged``, since the stretches
    /// are metres along another line.
    let climbMeters: Double
    /// The highest height on the stretches it covered, along the line the
    /// trail draws now; `nil`, which is never the highest, when no point on
    /// them has one, and not read when ``trailHasChanged``, as
    /// ``climbMeters`` is not.
    var highestMeters: Double?
    let isRecordingsOwn: Bool
    /// The trail has been redrawn since this walk: the route's revision is not
    /// the one the walk was measured along, or the walk names none — the test
    /// ``WalkSummaryView`` makes. `false` for a walk whose trail is not among
    /// the hikes the sweep sums, since nothing is known to have changed about
    /// a line that is not there.
    let trailHasChanged: Bool
    /// Where the stretches it covered lie, along the line it was walked on;
    /// `nil` when that is not known, which counts as anywhere — see the file
    /// header. Not known for a walk along a line its trail has been redrawn
    /// from since, one whose trail the sweep does not sum, one that covered
    /// nothing, and a recording's own walk, which is never weighed.
    var footprint: LibraryFootprint?
    /// The row's own id (``HikeWalk/id``), which an outing of this walk is
    /// named by; `nil` for facts that were not read from a row.
    var walkID: UUID?
    /// How much of its trail the walk covered, from 0 to 1, by the trail's
    /// length at the time (``HikeWalk/coveredFraction``). Read by the
    /// history's rows and by no figure.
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

    /// One month of the hiker's calendar, as it is laid beside the same month
    /// of the year before: its number, and whether it is the repeat of that
    /// number a Chinese leap year inserts after it.
    struct Month: Hashable, Comparable, Sendable {
        let number: Int
        let isLeap: Bool

        /// A chart category is an identity, independent of how a locale
        /// names the month or abbreviates a leap month.
        var chartKey: String { "\(number)-\(isLeap)" }

        static func < (lhs: Self, rhs: Self) -> Bool {
            (lhs.number, lhs.isLeap ? 1 : 0) < (rhs.number, rhs.isLeap ? 1 : 0)
        }
    }

    /// How far was walked in one month of a year.
    struct MonthDistance: Equatable, Sendable {
        let month: Month
        /// The month's span in the calendar, which is what names it: one
        /// number can be two months, as a Hebrew year's 7 is Adar, or Adar II
        /// in a leap year.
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
    /// This year so far: from its first day to the moment the figures are
    /// summed at, and nothing dated after it — see the file header.
    let thisYear: Figures
    let lastYear: Figures
    /// Last year as far as it had got by this day: what this year so far is
    /// fairly held against, where the whole of ``lastYear`` is eleven months
    /// ahead of a year one month old.
    ///
    /// "This day" is the calendar's: one year back from the moment the
    /// figures are summed at, so Elul is held against Elul whether or not
    /// either year had an Adar I. Never outside last year.
    let lastYearByNow: Figures
    let allTime: Figures
    /// Distance by month, in the calendar's order: every month the year has,
    /// whether or not anything was walked in it — see the file header.
    let monthsThisYear: [MonthDistance]
    let monthsLastYear: [MonthDistance]
    /// The chart's columns: every month either year has, in order, with each
    /// year's distance in it, or `nil` for a year without that month — a
    /// common Hebrew year has no Adar I to stand beside a leap year's.
    ///
    /// Laid out once, with the months, because the chart's readout looks a
    /// column up for every month a finger passes over (#1723).
    let monthColumns: [MonthColumn]
    let longest: LibraryRecordCandidate?
    let highest: LibraryRecordCandidate?
    let steepest: LibraryRecordCandidate?

    /// How long a hike has to be before its gradient is a record rather than
    /// a steep few hundred metres of a driveway. An outing that climbed
    /// nothing is never the steepest, however long.
    static let steepestMinimumMeters = 1000.0

    init(
        hikes: [LibraryHikeFacts],
        walks: [LibraryWalkFacts],
        asOf date: Date,
        calendar: Calendar = .current
    ) {
        let outings = Self.outings(hikes: hikes, walks: walks, asOf: date)
        // A year number repeats across Japanese eras and Chinese cycles.
        // Start from the actual date, and step back from its year's start,
        // so year 1 compares with the preceding era/cycle's final year.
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
        let byNow = min(max(yearAgo, previous.start), previous.end)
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

    /// Every month either year has, in order — see ``monthColumns``.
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

    /// What the screen calls this year, wherever it names it: its heading,
    /// the figures over the chart, a bar read aloud.
    ///
    /// The calendar's own number for the year, and the one spelling of it.
    /// A date style is not a second: asked for a month with its year,
    /// Foundation writes a Chinese year 43 as "Mo11 2026", the Gregorian
    /// year it falls in, and the figure named "43" a moment before read as
    /// another year's under a finger. So nothing on the screen formats a
    /// year, and a month is named without one (``name(of:width:locale:)``).
    var yearName: String { String(year) }

    /// Last year, by the rule ``yearName`` follows.
    var previousYearName: String { String(previousYear) }

    /// Whether anything was walked last year. A hiker in their first year
    /// has no last year to be held against, and the screen draws none: no
    /// empty bars beside this year's, and no figure of nothing.
    var hasLastYear: Bool { lastYear.outings > 0 }

    /// Labels use the calendar and zone that made the buckets, and the
    /// reader's current language. A default date style could name a Hebrew
    /// month with its Gregorian name or change calendars after a sum.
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

    /// How far beyond the box of what a walk covered a clocked hike's line
    /// may lie and still be taken for the walk's ground: GPS beside a path,
    /// and a path a little off the line drawn for it.
    static let sameGroundMarginMeters = 200.0

    /// The outings walked by `date`: every one ``outings(hikes:walks:)``
    /// counts that had begun by then, one beginning at `date` itself
    /// included, as last year by now includes its own moment. A walk is
    /// weighed only against the clocks that had begun by then too, so what
    /// it gives up is counted. What every figure and every one of Siri's
    /// answers is read from — see the file header.
    static func outings(
        hikes: [LibraryHikeFacts],
        walks: [LibraryWalkFacts],
        asOf date: Date
    ) -> [LibraryOuting] {
        let begun = hikes.filter { hike in hike.clock.map { $0.start <= date } ?? true }
        return outings(hikes: begun, walks: walks).filter { $0.date <= date }
    }

    /// Every outing in the library, by the rules the file header gives,
    /// whenever it is dated.
    static func outings(hikes: [LibraryHikeFacts], walks: [LibraryWalkFacts]) -> [LibraryOuting] {
        let counted = hikes.filter { $0.hasClock && !$0.isFromCommunity }
        let clocks = RecordedClocks(counted.compactMap { hike in
            hike.clock.map { RecordedClocks.Clock(interval: $0, footprint: hike.footprint) }
        })
        let clocked = counted.map { hike in
            LibraryOuting(
                hikeID: hike.hikeID,
                // Every counted hike has a clock: `date` is never reached.
                date: hike.clock?.start ?? hike.date,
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

    /// The fraction of `walk`'s time no clock of a hike on its ground covers,
    /// from 0 to 1.
    private static func unrecordedShare(of walk: LibraryWalkFacts, clocks: RecordedClocks) -> Double {
        let length = walk.endedAt.timeIntervalSince(walk.startedAt)
        guard length > 0 else { return 1 }
        let recorded = clocks.seconds(from: walk.startedAt, to: walk.endedAt) { clock in
            couldShareGround(clock.footprint, walk.footprint)
        }
        return max(0, 1 - recorded / length)
    }

    /// Whether a clocked hike that lay at `clocked` could have been over the
    /// ground a walk at `walked` covered: either one not known counts as
    /// anywhere, so a clock is kept from a walk only by knowing it lay
    /// elsewhere.
    static func couldShareGround(_ clocked: LibraryFootprint?, _ walked: LibraryFootprint?) -> Bool {
        guard let clocked, let walked else { return true }
        return clocked.meets(walked, within: sameGroundMarginMeters)
    }

    private static func byID(_ hikes: [LibraryHikeFacts]) -> [UUID: LibraryHikeFacts] {
        hikes.keyed(by: \.hikeID, resolvingConflictsWith: { _, first, _ in first })
    }

    /// The year's months in `calendar`, each with the distance of the outings in
    /// it. The months are walked from the year's first day to its last, so a
    /// month nothing was walked in still has its bar.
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
    /// The two fetches the sweep makes. The app only ever makes ``store``'s;
    /// the seam is there so a test can make either one fail.
    ///
    /// The intents' read of the finished hikes makes the first of them through
    /// here too — see `HikeIntentCoordinator.finishedHikes()` — so a failing
    /// `hikes` fails that read as well, and a suite can see which thread it ran
    /// on.
    struct Reads: Sendable {
        var hikes: @Sendable (ModelContext) throws -> [Hike]
        var walks: @Sendable (ModelContext) throws -> [HikeWalk]

        static let store = Self(
            hikes: { try $0.fetch(FetchDescriptor<Hike>()) },
            walks: { try $0.fetch(FetchDescriptor<HikeWalk>()) }
        )
    }

    /// Every hike and walk in `container`, read once in a context of its own
    /// and walked into values. `@concurrent`, so a library as long as a
    /// hiker's walking life is walked off the main actor.
    ///
    /// Throws when either fetch does, rather than summing what the other one
    /// returned: a library that could not be read is not an empty one, and a
    /// walk read without its hikes loses the clocks that keep an afternoon
    /// from counting twice.
    ///
    /// `rows` are the rows the facts were made from, named as
    /// ``listRows(in:)`` names them.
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
        // The line each walked trail draws now, to tell a walk along it from
        // one along a line the trail has been redrawn from since. Hashed from
        // the route its figures are measured from, so a route is read once.
        let walkedIDs = Set(walks.map(\.hikeID))
        // The route itself only of a followed trail, since a followed walk is
        // the only one ``walkFacts(_:revisions:routes:)`` climbs and places
        // on the ground. Every saved recording has a walk of its own, so
        // keeping the route of every walked trail kept every recording's at
        // once.
        let followedIDs = Set(walks.filter { $0.endReason != .recorded }.map(\.hikeID))
        // The clock each recording's own walk keeps, for a line that has
        // lost its own — see ``Walked``.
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
                date: hike.date,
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

    /// Every row ``read(from:using:)`` makes facts of: every finished hike,
    /// and every walk. Identifiers alone, so no route is read: a recording's
    /// draft is left out, as the read leaves it out, and comes in as it is
    /// finished.
    @concurrent
    static func listRows(in container: ModelContainer) async throws -> Set<PersistentIdentifier> {
        assertOffMainThread("Listing the library must stay off the main thread")
        let context = ModelContext(container)
        let hikes = try context.fetchIdentifiers(FetchDescriptor<Hike>(predicate: #Predicate { !$0.isRecording }))
        let walks = try context.fetchIdentifiers(FetchDescriptor<HikeWalk>())
        return Set(hikes).union(walks)
    }

    /// What a recording's own walk says of when it was walked, read off the
    /// row so that no walk is kept for it.
    private struct KeptClock {
        let clock: DateInterval
        let activeSeconds: TimeInterval

        init(_ walk: HikeWalk) {
            clock = DateInterval(start: walk.startedAt, end: max(walk.startedAt, walk.endedAt))
            activeSeconds = walk.activeSeconds
        }
    }

    /// When a hike was walked and for how long: its line's own clock, from
    /// the first stamp to the last, or the clock its recording's walk keeps
    /// for a line that has none — see the file header. `nil` for a hike
    /// nobody is known to have walked.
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

        /// The ground the clock is the time of: `route` from its first
        /// stamped point to its last, or the whole of a line with no stamp
        /// to say which part, which is what a recording's is.
        func footprint(along route: [RouteCoordinate]) -> LibraryFootprint? {
            isKept ? LibraryFootprint(points: route.lazy.map(\.clCoordinate)) : LibraryFootprint(clockedPartOf: route)
        }
    }

    /// The *Totals* screen's figures: the library read, then counted, both
    /// off the main actor. The counting weighs every walk against the counted
    /// hikes' clocks, which grows with the library as the read does, so it
    /// does not come back to its caller's actor to do it (#1118).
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

    /// Every outing walked by `date` (``LibraryTotals/outings(hikes:walks:asOf:)``),
    /// with the hikes they were counted from, read and counted off the main
    /// actor for the same reason as ``totals(from:asOf:calendar:using:)``:
    /// Siri's questions about what has been walked.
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

    /// `walks` as values, each climbed, measured at its highest and placed,
    /// along the line its trail draws now when that is the line it was
    /// walked on — see the file header.
    ///
    /// A trail's profile is built once, on its first walk that needs it, and
    /// never for a recording's own walk, which the totals leave out: most
    /// hikes have one, and few have been followed.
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

    /// The highest height `route` has on `stretches`, metres along it as
    /// `profile`, built from it, measures them; `nil` when no point on them
    /// has one.
    ///
    /// A point's height, never one between two points, as a stretch's climb
    /// takes none of a step it cuts (``RouteProfile/climb(from:to:)``): a
    /// record is a height the walk passed. And only the points of the line
    /// ``RouteProfile/stretches(covering:)`` draws for the walk. At a pause
    /// the point the line stopped on and the one it resumed on stand at one
    /// distance, and a stretch that ends there reached the first of them,
    /// one that begins there the second. Taking both put a walk to where its
    /// trail was paused at the height it resumed at, a drive away.
    ///
    /// The matcher puts a fix at the very start of a piece a pause began one
    /// step of a `Double` past the join, so that it reads as that piece
    /// (``RouteProfile/nearestPoint(to:near:heading:headingOverridesReference:scope:)``),
    /// and a walk stores the distance as it came. So a stretch that begins
    /// one step past a point began on it: there, the point the line resumed
    /// on.
    ///
    /// `loneFixes` are the route's points with a pause on every side
    /// (``TrailRuns/loneFixes``), as a GPX segment of one point between two
    /// others is: the matcher matches nothing to or from one, and the line
    /// drawn for the walk leaves it out, so a stretch across its join never
    /// reached its height.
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
