//
//  TimestampIndex.swift
//  OpenHikesShared
//

import Foundation

/// A sorted timestamp index for proximity checks. Tolerance boundaries are
/// inclusive.
public struct TimestampIndex: Sendable {
    private let timestamps: [Date]

    public init<S: Sequence>(_ timestamps: S) where S.Element == Date {
        self.timestamps = timestamps.sorted()
    }

    public func contains(
        _ timestamp: Date,
        within tolerance: TimeInterval
    ) -> Bool {
        let clamped = max(0, tolerance)
        let earliest = timestamp.addingTimeInterval(-clamped)
        let candidate = lowerBound(for: earliest)
        guard candidate < timestamps.count else { return false }
        return timestamps[candidate]
            <= timestamp.addingTimeInterval(clamped)
    }

    /// Whether any timestamp falls in `range`, its lower end included and its
    /// upper end left out.
    public func containsAny(in range: Range<Date>) -> Bool {
        let candidate = lowerBound(for: range.lowerBound)
        guard candidate < timestamps.count else { return false }
        return timestamps[candidate] < range.upperBound
    }

    /// The first index whose timestamp is at or after `timestamp`, or
    /// `endIndex` when none is.
    ///
    /// swift-algorithms' `partitioningIndex` by hand, because this package has
    /// no dependencies (*Layout and targets* in `AGENTS.md`).
    private func lowerBound(for timestamp: Date) -> Int {
        var lower = timestamps.startIndex
        var upper = timestamps.endIndex
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if timestamps[middle] < timestamp {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower
    }
}
