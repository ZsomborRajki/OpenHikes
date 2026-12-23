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
    /// A hike whose clock began at `start`, or one with no clock when that is
    /// `nil`. Its moving time is an hour whatever its clock says.
    static func hike(
        on start: Date?,
        meters: Double = 8000,
        id: UUID = UUID(),
        title: String = "Walk",
        climb: Double? = 100,
        highest: Double? = 1000,
        lasting seconds: TimeInterval = 3600,
        community: Bool = false,
        lying footprint: LibraryFootprint? = nil
    ) -> LibraryHikeFacts {
        LibraryHikeFacts(
            hikeID: id,
            title: title,
            distanceMeters: meters,
            climbMeters: climb,
            highestMeters: highest,
            movingSeconds: start.map { _ in 3600 },
            clock: start.map { DateInterval(start: $0, duration: seconds) },
            isFromCommunity: community,
            footprint: footprint
        )
    }
}

extension LibraryWalkFacts {
    /// A walk along the trail `hikeID`. Without `walked` it never turned back,
    /// and walked what it covered.
    static func walk(
        of hikeID: UUID,
        on start: Date,
        covered: Double = 2000,
        walked: Double? = nil,
        climb: Double = 0,
        highest: Double? = nil,
        lasting seconds: TimeInterval = 1800,
        recordingsOwn: Bool = false,
        trailChanged: Bool = false,
        lying footprint: LibraryFootprint? = nil,
        id: UUID? = UUID(),
        fraction: Double = 0.5
    ) -> LibraryWalkFacts {
        LibraryWalkFacts(
            hikeID: hikeID,
            startedAt: start,
            endedAt: start.addingTimeInterval(seconds),
            coveredMeters: covered,
            walkedMeters: walked ?? covered,
            activeSeconds: max(0, seconds),
            climbMeters: climb,
            highestMeters: highest,
            isRecordingsOwn: recordingsOwn,
            trailHasChanged: trailChanged,
            footprint: footprint,
            walkID: id,
            coveredFraction: fraction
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
