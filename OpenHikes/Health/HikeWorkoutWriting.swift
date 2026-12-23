//
//  HikeWorkoutWriting.swift
//  OpenHikes
//
//  The seam between a finished recording and the hiker's Health store.
//
//  HealthKit is unavailable in a hosted test, so
//  ``OpenHikesModel/makeWorkoutWriter()`` returns `nil` there. What is worth
//  asserting sits above this protocol, or above ``HealthWorkoutStore`` under
//  it.
//
//  Write-only: the app needs nothing from Health, and the purpose strings in
//  `OpenHikes/Info.plist` promise that nothing is read. Off until the hiker
//  turns it on (``SettingsSwitch/saveHikesToHealth``), because Health is their
//  most sensitive store.
//

import Foundation
import OpenHikesData

/// Everything a workout carries, as values.
nonisolated struct HikeWorkoutRequest: Equatable, Sendable {
    /// Everything a write saves is tagged with this, for a deletion to find.
    let hikeID: UUID
    let startedAt: Date
    /// When the hiker stopped by the clock, pauses included: see
    /// ``HikeWorkoutPauses/end(stoppedAt:startedAt:route:)``.
    let endedAt: Date
    /// Written as pause and resume events, so that Health's duration is the
    /// time the hike shows.
    let pauses: [DateInterval]
    /// The figure the hike itself shows.
    let distanceMeters: Double
    /// `nil` when no two points carried a trusted altitude, which is not a
    /// climb of zero.
    let elevationGainMeters: Double?
    /// `nil` exactly when ``elevationGainMeters`` is.
    let elevationLossMeters: Double?
    /// `nil` when the app holds no reading about this walk: see
    /// ``HikeWorkoutWeather``.
    let weather: HikeWorkoutWeather?
    let route: [RouteCoordinate]
}

/// Writes a finished hike into the hiker's Health store.
@MainActor
protocol HikeWorkoutWriting: Sendable {
    /// Writes `request` as a hiking workout, with everything it saves tagged.
    ///
    /// A write that fails after its first sample takes back what it saved
    /// before it throws. A workout that a locked phone saved and did not hand
    /// back counts as written.
    func write(_ request: HikeWorkoutRequest) async throws

    /// Removes the workout, the route and the distance a write for `hikeID`
    /// saved.
    ///
    /// By the tag and not by object: `HKHealthStore.delete(_:)` takes the
    /// object, which would have to be fetched, and so read access asked for.
    /// `deleteObjects(of:predicate:)` needs only share access and reaches only
    /// what this app saved. Each type is named, because nothing says that a
    /// workout takes its route or its samples with it.
    ///
    /// The hike is deleted whether or not this lands, so its caller logs a
    /// throw and moves on.
    func deleteWorkout(of hikeID: UUID) async throws

    /// Takes out what a write for `hikeID` saved, so that a write of the hike's
    /// new line can take its place: see ``RouteEditWorkout``.
    ///
    /// The workout goes last, unlike in ``deleteWorkout(of:)``, which can throw
    /// after it is gone: a replacement writes only once this returns, so that
    /// throw would cost the hike its workout.
    ///
    /// Takes nothing out unless the hiker still lets this app write workouts,
    /// and passes over any other type they refuse. For a hiker never asked it
    /// returns at once, and the write after it asks.
    func deleteWorkoutToReplace(of hikeID: UUID) async throws
}
