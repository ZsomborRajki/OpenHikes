//
//  LibraryHistory.swift
//  OpenHikes
//
//  *History*: every activity the hiker has made, newest first, a month to a
//  section. The library is lines with walks on them, and its list is the
//  lines; this is the same library by the day it was walked.
//
//  ## What is listed
//
//  What *Totals* counts, and nothing else: one row for each outing
//  ``LibraryTotals/outings(hikes:walks:asOf:)`` returns, so the list is as
//  long as *Totals* says the hiker has activities. An outing is a hike that
//  carries a clock, a recording or a GPX file with times, or one walk along
//  a saved trail. `LibraryTotals.swift` argues each rule, and three of them
//  show here:
//
//  - A recording is one row, the hike's, and the walk it wrote of itself is
//    not a second one.
//  - A walk that lay wholly inside the clock of a hike over the same ground
//    is that afternoon's second copy and is left out, as *Record Instead*
//    leaves one. It is still in its trail's own History.
//  - An outing that begins after now has not been made yet.
//
//  ## What a row says
//
//  A walk's row carries the walk's own figures, the ground it covered and
//  its active time, as its summary does when the row is opened. *Totals*
//  counts less of a walk that a clock overlapped in part, and a row that
//  showed the share would disagree with the screen it opens.
//
//  A row names its hike by id and carries no title and no colour: the list
//  draws both from the hike as it is now, so a rename shows without a read.
//
//  ## A walk whose trail is not in the library
//
//  iCloud brings a walk's row and its trail's separately, so a walk can be
//  here before the trail it was along, and one device can delete a trail
//  while another saves a walk along it. *Totals* counts such a walk, which
//  was walked whatever became of its trail, so it is listed too, from what
//  its own row says, and says so (``Entry/Walk/trailIsMissing``): its row
//  has no name and no line to draw until the trail arrives.
//
//  That is told from a hike that has gone since the read, which the list
//  simply leaves out until the next one (``months(drawing:)``). Deleting a
//  trail takes its walks with it, and they would otherwise stand as rows
//  with no name for the moment the read takes.
//
//  ## Where it is worked out
//
//  Off the main actor, from the values the *Totals* sweep reads
//  (``LibraryTotalsSweep/read(from:using:)``), and it comes back as values:
//  see ``ShownLibrary``, which keeps it true to the library.
//

import Foundation

/// The hiker's activities, newest first, by month — see the file header.
nonisolated struct LibraryHistory: Equatable, Sendable {
    /// One activity: a clocked hike, or one walk along a saved trail.
    struct Entry: Identifiable, Equatable, Sendable {
        /// What makes an entry a walk along a saved trail.
        struct Walk: Equatable, Sendable {
            /// The row's own id (``HikeWalk/id``), which opens its summary.
            let id: UUID
            /// How much of the trail it covered, from 0 to 1.
            let coveredFraction: Double
            /// Whether the library held no trail for it when it was read —
            /// see the file header.
            var trailIsMissing = false
        }

        /// The hike it was, or the trail it was along.
        let hikeID: UUID
        /// When it began: a clocked hike's first stamp, a walk's start.
        let date: Date
        /// How far it went: a clocked hike's distance, or the ground a walk
        /// covered.
        let distanceMeters: Double
        /// How long it took: a clocked hike's moving time, or a walk's
        /// active time.
        let seconds: TimeInterval
        /// `nil` for a clocked hike.
        let walk: Walk?

        /// The walk's id, or the hike's: a hike is one entry at most, and
        /// each of its walks another.
        var id: UUID { walk?.id ?? hikeID }
    }

    /// A month of the hiker's calendar with an activity in it.
    struct Month: Identifiable, Equatable, Sendable {
        let interval: DateInterval
        /// Newest first, and never empty.
        let entries: [Entry]

        var id: Date { interval.start }

        /// A day well inside the month, so that no zone's offset names it
        /// for the month on either side.
        var middle: Date { interval.start.addingTimeInterval(interval.duration / 2) }
    }

    /// Newest first. A month nothing was walked in is not listed.
    let months: [Month]
    /// The calendar the months are cut by, which names them.
    let calendar: Calendar

    var isEmpty: Bool { months.isEmpty }

    /// How many activities are listed, which is *Totals*' count of them.
    var count: Int { months.reduce(0) { $0 + $1.entries.count } }

    /// The activities made by `date`, by month in `calendar`.
    init(hikes: [LibraryHikeFacts], walks: [LibraryWalkFacts], asOf date: Date, calendar: Calendar) {
        let walked = [UUID: LibraryWalkFacts](
            walks.compactMap { walk in walk.walkID.map { ($0, walk) } },
            uniquingKeysWith: { first, _ in first }
        )
        let trails = Set(hikes.map(\.hikeID))
        let entries = LibraryTotals.outings(hikes: hikes, walks: walks, asOf: date)
            .compactMap { Entry($0, walked: walked, trails: trails) }
            // Two that began in the same instant keep one order across reads.
            .sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }
        self.init(entries: entries, calendar: calendar)
    }

    /// - Parameter entries: Newest first.
    init(entries: [Entry], calendar: Calendar) {
        var closed: [Month] = []
        var open: (interval: DateInterval, entries: [Entry])?
        for entry in entries {
            if let month = open, month.interval.start <= entry.date, entry.date < month.interval.end {
                open?.entries.append(entry)
                continue
            }
            if let month = open { closed.append(Month(interval: month.interval, entries: month.entries)) }
            // A date no month of the calendar holds is a month of its own.
            let interval = calendar.dateInterval(of: .month, for: entry.date)
            open = (interval ?? DateInterval(start: entry.date, duration: 0), [entry])
        }
        if let month = open { closed.append(Month(interval: month.interval, entries: month.entries)) }
        months = closed
        self.calendar = calendar
    }

    /// The months as a list holding `hikes` can draw them: every activity
    /// whose hike is among them, and every walk that had no trail when it
    /// was read, which is drawn without one. An activity whose hike has gone
    /// since the read is left out, and so is a month with nothing left in
    /// it, so no header stands over no rows.
    func months(drawing hikes: Set<UUID>) -> [Month] {
        months.compactMap { month in
            let drawn = month.entries.filter { entry in
                hikes.contains(entry.hikeID) || entry.walk?.trailIsMissing == true
            }
            return drawn.isEmpty ? nil : Month(interval: month.interval, entries: drawn)
        }
    }

    /// The month's name with its year, as the hiker's calendar and `locale`
    /// write it: one spelling for every header, since Foundation's styles
    /// name some calendars' years differently from one another.
    func name(of month: Month, locale: Locale) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return month.middle.formatted(style.month(.wide).year())
    }
}

nonisolated private extension LibraryHistory.Entry {
    /// The entry an outing is, or `nil` for a walk the sweep did not read
    /// from a row, which nothing could open.
    init?(_ outing: LibraryOuting, walked: [UUID: LibraryWalkFacts], trails: Set<UUID>) {
        guard outing.isWalk else {
            self.init(
                hikeID: outing.hikeID,
                date: outing.date,
                distanceMeters: outing.distanceMeters,
                seconds: outing.movingSeconds,
                walk: nil
            )
            return
        }
        guard let id = outing.walkID, let walk = walked[id] else { return nil }
        self.init(
            hikeID: outing.hikeID,
            date: outing.date,
            distanceMeters: walk.coveredMeters,
            seconds: walk.activeSeconds,
            walk: Walk(
                id: id,
                coveredFraction: walk.coveredFraction,
                trailIsMissing: !trails.contains(outing.hikeID)
            )
        )
    }
}
