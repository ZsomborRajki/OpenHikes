//
//  RecordedClocks.swift
//  OpenHikes
//
//  Every counted hike's clock, sorted by start, so that *Totals* need not
//  look at every clock in the library for each walk. No clock that began more
//  than the longest clock's length before a walk can reach into it, so the
//  search starts there. One very long clock, such as a GPX stamped across a
//  year, widens that window for every walk.
//

import Algorithms
import Foundation

nonisolated struct RecordedClocks: Sendable {
    /// One counted hike's clock, and where its line lay over it.
    struct Clock: Equatable, Sendable {
        let interval: DateInterval
        /// See ``LibraryHikeFacts/footprint``.
        let footprint: LibraryFootprint?
    }

    /// In order of start, each longer than an instant.
    private let clocks: [Clock]
    /// The longest clock's length, and 0 for no clocks.
    private let longest: TimeInterval

    init(_ clocks: [Clock]) {
        self.clocks = clocks
            .filter { $0.interval.end > $0.interval.start }
            .sorted { $0.interval.start < $1.interval.start }
        longest = self.clocks.map(\.interval.duration).max() ?? 0
    }

    /// How much of `start` to `end` the clocks `counting` keeps cover, each
    /// instant once.
    func seconds(from start: Date, to end: Date, counting counts: (Clock) -> Bool) -> TimeInterval {
        var seconds: TimeInterval = 0
        // How far the clocks summed so far reach: they come in order of
        // start, so whatever of the next one lies before this is summed.
        var reached = start
        let first = clocks.partitioningIndex { $0.interval.start >= start - longest }
        for clock in clocks[first...] {
            guard clock.interval.start < end else { break }
            guard clock.interval.end > reached, counts(clock) else { continue }
            let from = max(reached, clock.interval.start)
            let to = min(end, clock.interval.end)
            guard to > from else { continue }
            seconds += to.timeIntervalSince(from)
            reached = to
        }
        return seconds
    }
}
