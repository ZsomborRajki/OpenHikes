//
//  OutingLibrarySuite.swift
//  OpenHikesTests
//

import Foundation
import OpenHikesData
import SwiftData

/// Fills the library an intent is asked about. Each row is saved: the coordinator reads through another context.
protocol OutingLibrarySuite {
    var context: ModelContext { get }
    var now: Date { get }
}

extension OutingLibrarySuite {
    /// `clock` is the line's first and last stamps, `nil` for one only drawn, and dates the hike ahead of `date`.
    @discardableResult func insertHike(
        title: String = "Hike", // swiftlint:disable:this function_default_parameter_at_end
        distanceMeters: Double,
        clock: (start: Date, end: Date)?,
        date: Date? = nil,
        configure: (Hike) -> Void = { _ in /* no-op */ }
    ) throws -> Hike {
        // swiftlint:disable no_magic_numbers
        let route = [
            RouteCoordinate(latitude: 47.63, longitude: 12.86, timestamp: clock?.start),
            RouteCoordinate(latitude: 47.64, longitude: 12.86, timestamp: clock?.end),
        ]
        // swiftlint:enable no_magic_numbers
        let hike = Hike(
            title: title,
            distanceMeters: distanceMeters,
            date: clock?.start ?? date ?? now,
            route: route
        )
        context.insert(hike)
        configure(hike)
        try context.save()
        return hike
    }

    /// Active for the whole of it unless told otherwise.
    func insertWalk(
        on trail: Hike,
        from start: Date,
        to end: Date,
        coveredMeters: Double,
        activeSeconds: TimeInterval? = nil
    ) throws {
        let walk = Fixture.walk(
            of: trail,
            from: start,
            seconds: end.timeIntervalSince(start),
            covering: coveredMeters,
            endReason: .reachedEnd
        )
        if let activeSeconds { walk.activeSeconds = activeSeconds }
        try context.save()
    }
}
