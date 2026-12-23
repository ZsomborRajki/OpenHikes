//
//  LibraryHistory.swift
//  OpenHikes
//
//  *History*: every activity the hiker has made, newest first, a month to a
//  section. It lists what *Totals* counts and nothing else, one row an outing:
//  `LibraryTotals.swift` has the rules.
//
//  A walk's row carries the walk's own figures, as its summary does when the
//  row is opened. *Totals* counts less of a walk that a clock overlapped in
//  part, and a row that showed that share would disagree with the screen it
//  opens.
//
//  A row names its hike by id and carries no title and no color: the list draws
//  both from the hike as it is now, so a rename shows without a read.
//

import Foundation

/// The hiker's activities, newest first, by month.
nonisolated struct LibraryHistory: Equatable, Sendable {
    struct Entry: Identifiable, Equatable, Sendable {
        struct Walk: Equatable, Sendable {
            /// ``HikeWalk/id``, which opens its summary.
            let id: UUID
            /// From 0 to 1.
            let coveredFraction: Double
            /// Whether the library held no trail for it when it was read.
            /// iCloud brings a walk and its trail separately, and one device
            /// can delete a trail while another saves a walk along it. *Totals*
            /// counts such a walk, so it is listed too, with no name and no
            /// line until the trail arrives.
            var trailIsMissing = false
        }

        /// The hike it was, or the trail it was along.
        let hikeID: UUID
        let date: Date
        /// A clocked hike's distance, or the ground a walk covered.
        let distanceMeters: Double
        /// A clocked hike's moving time, or a walk's active time.
        let seconds: TimeInterval
        /// `nil` for a clocked hike.
        let walk: Walk?

        /// A hike is one entry at most, and each of its walks another.
        var id: UUID { walk?.id ?? hikeID }
    }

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

    /// The months as a list holding `hikes` can draw them. An activity whose
    /// hike has gone since the read is left out, or a deleted trail's walks
    /// would stand as rows with no name until the next read. A walk that never
    /// had a trail here is drawn without one.
    func months(drawing hikes: Set<UUID>) -> [Month] {
        months.compactMap { month in
            let drawn = month.entries.filter { entry in
                hikes.contains(entry.hikeID) || entry.walk?.trailIsMissing == true
            }
            return drawn.isEmpty ? nil : Month(interval: month.interval, entries: drawn)
        }
    }

    /// One spelling for every header, because Foundation's styles name some
    /// calendars' years differently from one another.
    func name(of month: Month, locale: Locale) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return month.middle.formatted(style.month(.wide).year())
    }
}

nonisolated private extension LibraryHistory.Entry {
    /// `nil` for a walk the sweep did not read from a row, which nothing could
    /// open.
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
