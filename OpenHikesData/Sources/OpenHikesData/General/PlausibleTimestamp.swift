//
//  PlausibleTimestamp.swift
//  OpenHikesData
//
//  Whether a time read out of somebody else's file can be a moment a person
//  walked. One that cannot is absent, and the point stays on the line.
//
//  One placeholder at the front of a file turns a two-hour walk into one of
//  decades and files it under the wrong century: the Unix epoch an Android
//  `Location.time` of zero becomes, the `0001-01-01` of a .NET exporter's
//  `DateTime.MinValue`, the 1989-12-31 epoch of FIT timestamps.
//

import Foundation

nonisolated public enum PlausibleTimestamp {
    private static let earliestUnixSeconds: TimeInterval = 631_152_000

    /// 1990-01-01T00:00:00Z: early enough for any recorded GPS track, and after
    /// every placeholder named above.
    public static let earliest = Date(timeIntervalSince1970: earliestUnixSeconds)

    /// A day, for a device whose clock is a time zone ahead of the one reading
    /// its file.
    public static let futureTolerance: TimeInterval = 24 * 60 * 60

    public static func validated(_ date: Date?, now: Date = .now) -> Date? {
        // Both comparisons accept a NaN date, so the window alone lets one in.
        guard let date, date.timeIntervalSinceReferenceDate.isFinite,
              date >= earliest, date <= now.addingTimeInterval(futureTolerance)
        else { return nil }
        return date
    }
}
