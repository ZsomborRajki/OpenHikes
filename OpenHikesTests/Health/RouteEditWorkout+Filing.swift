//
//  RouteEditWorkout+Filing.swift
//  OpenHikesTests
//
//  An edit's replacement without an edit: the line filed as the edit's
//  commit files it, saved, and the replacement asked for after it.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData

extension RouteEditWorkout {
    /// Files `route` as the workout `hike` owes Health, as a saved edit that
    /// replaces its workout does, and asks for the replacement.
    ///
    /// - Returns: The task that makes it, for a suite to wait on.
    @discardableResult static func replace(
        _ hike: Hike,
        with route: [RouteCoordinate],
        distanceMeters: Double,
        through health: HikeWorkoutAccess
    ) throws -> Task<Void, Never> {
        _ = file(route, distanceMeters: distanceMeters, for: hike, replacing: true)
        try health.container.mainContext.save()
        return replace(of: hike.id, through: health)
    }
}
