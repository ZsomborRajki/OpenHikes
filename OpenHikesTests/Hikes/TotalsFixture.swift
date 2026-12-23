//
//  TotalsFixture.swift
//  OpenHikesTests
//
//  The hikes, days and walks the suites about *Totals* add up.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension Calendar {
    /// A calendar whose days do not depend on where the machine is.
    static func fixed(_ identifier: Identifier, zone: String = "GMT") -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
        return calendar
    }

    /// The start of a day, numbered as this calendar numbers it.
    func day(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try #require(date(from: DateComponents(year: year, month: month, day: day)))
    }
}

extension LibraryHikeFacts {
    /// An hour's hike of the hiker's own, with no climb and no heights.
    static func hike(on date: Date, meters: Double) -> LibraryHikeFacts {
        let hour: TimeInterval = 3600
        return LibraryHikeFacts(
            hikeID: UUID(),
            title: "Walk",
            distanceMeters: meters,
            climbMeters: 0,
            highestMeters: nil,
            movingSeconds: hour,
            clock: DateInterval(start: date, duration: hour),
            isFromCommunity: false
        )
    }
}

enum TotalsFixture {
    /// When ``library(along:walking:beside:)``'s walk set off.
    static let walkedAt = Date(timeIntervalSince1970: walkedAtSeconds)
    private static let walkedAtSeconds: TimeInterval = 1_790_000_000

    /// March and May of 2026, and March of 2025 when `lastYearMeters` is
    /// given, summed in June 2026.
    static func twoYears(lastYearMeters: Double? = 500) throws -> LibraryTotals {
        // swiftlint:disable no_magic_numbers
        let gregorian = Calendar.fixed(.gregorian)
        var hikes: [LibraryHikeFacts] = try [
            .hike(on: gregorian.day(2026, 3, 10), meters: 4000),
            .hike(on: gregorian.day(2026, 5, 2), meters: 2500),
        ]
        if let lastYearMeters {
            try hikes.append(.hike(on: gregorian.day(2025, 3, 20), meters: lastYearMeters))
        }
        return try LibraryTotals(hikes: hikes, walks: [], asOf: gregorian.day(2026, 6, 1), calendar: gregorian)
        // swiftlint:enable no_magic_numbers
    }

    static func key(ofMonth number: Int, in totals: LibraryTotals) throws -> String {
        try #require(totals.monthColumns.first { $0.month.number == number }).month.chartKey
    }

    /// The totals the real sweep reads from a library holding `trail`, never
    /// recorded itself, one walk along it over `intervals`, each stretch
    /// written the way it was walked, and `others`.
    static func library(
        along trail: [RouteCoordinate],
        walking intervals: [Double],
        beside others: [Hike] = []
    ) async throws -> (totals: LibraryTotals, trailID: UUID) {
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let total = RouteProfile(route: trail).totalDistanceMeters
        let hike = Hike(title: "Trail", distanceMeters: total, route: trail)
        context.insert(hike)
        for other in others {
            context.insert(other)
        }
        let coverage = TrailWalkCoverage(intervals: intervals, furthestDistanceMeters: 0)
        let activeSeconds: TimeInterval = 3600
        context.insert(HikeWalk(
            hikeID: hike.id,
            startedAt: walkedAt,
            endedAt: walkedAt.addingTimeInterval(activeSeconds),
            activeSeconds: activeSeconds,
            coveredIntervals: coverage.intervals,
            furthestDistanceMeters: coverage.furthestDistanceMeters,
            routeDistanceMeters: total,
            endReason: .ended,
            routeRevision: TrailWalkRecord.routeRevision(of: hike.route)
        ))
        try context.save()
        let read = try await LibraryTotalsSweep.read(from: container)
        return (LibraryTotals(hikes: read.hikes, walks: read.walks, asOf: walkedAt), hike.id)
    }
}
