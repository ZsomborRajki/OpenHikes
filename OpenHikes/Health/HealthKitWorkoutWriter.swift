//
//  HealthKitWorkoutWriter.swift
//  OpenHikes
//
//  The one file that calls HealthKit. A workout is written once its hike is
//  saved, never while it is recorded, because Health must not hold a walk this
//  app does not.
//
//  A write can fail part way, and the app never asks to read Health, so nothing
//  can look for what was left:
//
//  - `addSamples` saves the distance as it is added, and `discardWorkout()`
//    does not take it back. A failure from there on deletes what was saved.
//  - `finishWorkout()` answers `nil` when it saved the workout on a locked
//    phone. That counts as written, without a route, because a route needs the
//    workout itself.
//  - Everything a write saves carries the hike's id as
//    `HKMetadataKeyExternalUUID`, for a deletion to find it by.
//
//  A hiker can refuse one type and allow the others. Each part is asked about
//  first, and a refused one is left out, so that it does not cost the hike its
//  workout.
//

import CoreLocation
import Foundation
import HealthKit
import OpenHikesData
import os

@MainActor
final class HealthKitWorkoutWriter: HikeWorkoutWriting {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Health")

    private let store: any HealthWorkoutStore

    init(store: any HealthWorkoutStore = HealthKitStore()) {
        self.store = store
    }

    /// What a write saves, and so what a deletion takes back.
    nonisolated private static var savedTypes: [HKSampleType] {
        [
            HKQuantityType.workoutType(),
            HKSeriesType.workoutRoute(),
            HKQuantityType(.distanceWalkingRunning),
        ]
    }

    /// The longest walk Health takes, four days on iOS 27. HealthKit answers a
    /// longer sample with an Objective-C exception, which Swift cannot catch.
    nonisolated static let longestWorkout = savedTypes
        .filter(\.isMaximumDurationRestricted)
        .map(\.maximumAllowedDuration)
        .min() ?? .infinity

    /// Write-only: see ``HikeWorkoutWriting``.
    private var shareTypes: Set<HKSampleType> { Set(Self.savedTypes) }

    /// `false` where there is no Health store, as on a Mac. Asked before a
    /// writer is made, because the writer never asks.
    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var isAuthorizationDetermined: Bool {
        store.authorizationStatus(for: HKQuantityType.workoutType()) != .notDetermined
    }

    /// What came of asking is read from the store afterwards, type by type.
    private func requestAuthorization() async {
        do {
            try await store.requestAuthorization(toShare: shareTypes)
        } catch {
            Self.logger.error(
                "Health authorization failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    func write(_ request: HikeWorkoutRequest) async throws {
        guard request.endedAt.timeIntervalSince(request.startedAt) <= Self.longestWorkout else {
            throw HikeWorkoutFailure.tooLong
        }

        // Asked at the first write and not when the switch is flipped, and
        // once: HealthKit answers a second request for a refused type by doing
        // nothing.
        if !isAuthorizationDetermined {
            await requestAuthorization()
        }

        // Type by type: see this file's header. A question still open after
        // asking is not the hiker's answer, because a request the system could
        // not show leaves it open, so the walk stays owed.
        guard isSharingAuthorized(HKQuantityType.workoutType()) else {
            throw isAuthorizationDetermined ? HikeWorkoutFailure.notAuthorized : HikeWorkoutFailure.notDetermined
        }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .hiking
        configuration.locationType = .outdoor

        let builder = store.workoutBuilder(for: configuration)
        try await builder.beginCollection(at: request.startedAt)
        let events = Self.events(for: request)
        if !events.isEmpty {
            try await builder.addWorkoutEvents(events)
        }
        // From the distance sample on, Health can hold part of this write.
        do {
            if isSharingAuthorized(HKQuantityType(.distanceWalkingRunning)) {
                try await builder.addSamples([Self.distanceSample(for: request)])
            }
            try await builder.addMetadata(Self.metadata(for: request))
            try await builder.endCollection(at: request.endedAt)
            guard try await builder.finishWorkout() else {
                // Saved, and not handed back: a locked phone.
                Self.logger.notice(
                    """
                    Health kept the workout for \(request.hikeID, privacy: .private) \
                    while the device was locked, without its route
                    """
                )
                return
            }
        } catch {
            await takeBack(request.hikeID)
            throw error
        }

        // After the workout, because a route needs one to belong to, and apart
        // from it, so that a route that fails does not cost the workout.
        if isSharingAuthorized(HKSeriesType.workoutRoute()) {
            await attachRoute(request, to: builder)
        }
    }

    private func isSharingAuthorized(_ type: HKObjectType) -> Bool {
        store.authorizationStatus(for: type) == .sharingAuthorized
    }

    /// Asks for every type even after one refuses, because a hiker can turn one
    /// off and leave the others on. Throws the first refusal.
    ///
    /// A count of zero is no error: the hiker may have deleted the workout in
    /// the Health app.
    func deleteWorkout(of hikeID: UUID) async throws {
        var refusal: (any Error)?
        for type in Self.savedTypes {
            do {
                try await store.deleteObjects(of: type, predicate: Self.tagged(hikeID))
            } catch {
                refusal = refusal ?? error
            }
        }
        if let refusal { throw refusal }
    }

    /// The route goes before the distance: a workout kept because the distance
    /// would not go has lost only the line on its map.
    ///
    /// A hiker never asked has let this app save nothing, so there is nothing
    /// to take out, and the write after this one asks.
    func deleteWorkoutToReplace(of hikeID: UUID) async throws {
        guard isAuthorizationDetermined else { return }
        let workout = HKQuantityType.workoutType()
        guard isSharingAuthorized(workout) else {
            throw HikeWorkoutFailure.notAuthorized
        }
        let attached: [HKSampleType] = [HKSeriesType.workoutRoute(), HKQuantityType(.distanceWalkingRunning)]
        for type in attached where isSharingAuthorized(type) {
            try await store.deleteObjects(of: type, predicate: Self.tagged(hikeID))
        }
        try await store.deleteObjects(of: workout, predicate: Self.tagged(hikeID))
    }

    /// Logged and not thrown: the caller hears of the write's own failure, and
    /// the hike's deletion asks again for whatever this leaves.
    private func takeBack(_ hikeID: UUID) async {
        do {
            try await deleteWorkout(of: hikeID)
        } catch {
            Self.logger.error(
                """
                A failed Health write kept what it saved for \(hikeID, privacy: .private): \
                \(error.localizedDescription, privacy: .public)
                """
            )
        }
    }

    private static func tag(_ hikeID: UUID) -> [String: Any] {
        [HKMetadataKeyExternalUUID: hikeID.uuidString]
    }

    private static func tagged(_ hikeID: UUID) -> NSPredicate {
        HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeyExternalUUID,
            allowedValues: [hikeID.uuidString]
        )
    }

    /// HealthKit leaves the time between a pause and a resume out of the
    /// workout's duration. No resume for a pause that runs to the end, which
    /// would say that the walk started again.
    private static func events(for request: HikeWorkoutRequest) -> [HKWorkoutEvent] {
        request.pauses.flatMap { pause in
            var events = [Self.event(.pause, at: pause.start)]
            if pause.end < request.endedAt {
                events.append(Self.event(.resume, at: pause.end))
            }
            return events
        }
    }

    private static func event(_ type: HKWorkoutEventType, at date: Date) -> HKWorkoutEvent {
        HKWorkoutEvent(type: type, dateInterval: DateInterval(start: date, duration: 0), metadata: nil)
    }

    /// A missing key draws nothing in Health, where a zero would be a claim.
    private static func metadata(for request: HikeWorkoutRequest) -> [String: Any] {
        var metadata = tag(request.hikeID)
        if let ascent = request.elevationGainMeters {
            metadata[HKMetadataKeyElevationAscended] = HKQuantity(unit: .meter(), doubleValue: ascent)
        }
        if let descent = request.elevationLossMeters {
            metadata[HKMetadataKeyElevationDescended] = HKQuantity(unit: .meter(), doubleValue: descent)
        }
        if let weather = request.weather {
            metadata[HKMetadataKeyWeatherTemperature] = HKQuantity(
                unit: .degreeCelsius(),
                doubleValue: weather.temperature.converted(to: .celsius).value
            )
            metadata[HKMetadataKeyWeatherHumidity] = HKQuantity(
                unit: .percent(),
                doubleValue: weather.humidity
            )
        }
        return metadata
    }

    /// The walked distance as one sample over the whole workout. A series
    /// worked out from the saved line could only disagree with the figure the
    /// hike shows.
    private static func distanceSample(for request: HikeWorkoutRequest) -> HKQuantitySample {
        HKQuantitySample(
            type: HKQuantityType(.distanceWalkingRunning),
            quantity: HKQuantity(unit: .meter(), doubleValue: request.distanceMeters),
            start: request.startedAt,
            end: request.endedAt,
            metadata: tag(request.hikeID)
        )
    }

    /// Logged and not thrown: the workout is in Health already.
    private func attachRoute(_ request: HikeWorkoutRequest, to builder: any HealthWorkoutBuilding) async {
        let locations = request.route.compactMap(Self.location)
        guard !locations.isEmpty else { return }
        do {
            try await builder.finishRoute(locations, metadata: Self.tag(request.hikeID))
        } catch {
            Self.logger.error(
                "Workout route not written: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    /// `nil` for a point with no timestamp. `Date.now` would put it on the walk
    /// at a time it never was.
    private static func location(from coordinate: RouteCoordinate) -> CLLocation? {
        guard let timestamp = coordinate.timestamp else { return nil }
        let position = CLLocationCoordinate2D(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        guard CLLocationCoordinate2DIsValid(position) else { return nil }
        return CLLocation(
            coordinate: position,
            altitude: coordinate.elevation ?? 0,
            horizontalAccuracy: kCLLocationAccuracyNearestTenMeters,
            verticalAccuracy: coordinate.elevation == nil ? -1 : kCLLocationAccuracyNearestTenMeters,
            timestamp: timestamp
        )
    }
}

// MARK: - The calls

/// The HealthKit calls a write and a deletion make, for a suite to script. Each
/// requirement is one call, except the route's two, so that every decision
/// stays in ``HealthKitWorkoutWriter``. It can ask to share only.
@MainActor
protocol HealthWorkoutStore {
    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus
    func requestAuthorization(toShare types: Set<HKSampleType>) async throws
    func workoutBuilder(for configuration: HKWorkoutConfiguration) -> any HealthWorkoutBuilding
    func deleteObjects(of type: HKObjectType, predicate: NSPredicate) async throws
}

/// One `HKWorkoutBuilder`, and the route that goes onto the workout it
/// finished.
@MainActor
protocol HealthWorkoutBuilding {
    func beginCollection(at date: Date) async throws
    func addWorkoutEvents(_ events: [HKWorkoutEvent]) async throws
    func addSamples(_ samples: [HKSample]) async throws
    func addMetadata(_ metadata: [String: Any]) async throws
    func endCollection(at date: Date) async throws
    /// Whether Health handed back the workout it saved. `false` is no failure:
    /// `HKWorkoutBuilder.h` says a nil workout with a nil error was saved, and
    /// is not available because the device is locked.
    func finishWorkout() async throws -> Bool
    /// Saves `locations` as the route of the workout ``finishWorkout()`` handed
    /// back, if it did.
    func finishRoute(_ locations: [CLLocation], metadata: [String: Any]) async throws
}

/// This phone's own Health store.
@MainActor
struct HealthKitStore: HealthWorkoutStore {
    private let store = HKHealthStore()

    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
        store.authorizationStatus(for: type)
    }

    func requestAuthorization(toShare types: Set<HKSampleType>) async throws {
        try await store.requestAuthorization(toShare: types, read: [])
    }

    func workoutBuilder(for configuration: HKWorkoutConfiguration) -> any HealthWorkoutBuilding {
        HealthKitBuilder(store: store, configuration: configuration)
    }

    func deleteObjects(of type: HKObjectType, predicate: NSPredicate) async throws {
        try await store.deleteObjects(of: type, predicate: predicate)
    }
}

@MainActor
private final class HealthKitBuilder: HealthWorkoutBuilding {
    private let store: HKHealthStore
    private let builder: HKWorkoutBuilder
    /// What `finishWorkout()` handed back, which the route is finished against.
    private var workout: HKWorkout?

    init(store: HKHealthStore, configuration: HKWorkoutConfiguration) {
        self.store = store
        builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
    }

    func beginCollection(at date: Date) async throws {
        try await builder.beginCollection(at: date)
    }

    func addWorkoutEvents(_ events: [HKWorkoutEvent]) async throws {
        try await builder.addWorkoutEvents(events)
    }

    func addSamples(_ samples: [HKSample]) async throws {
        try await builder.addSamples(samples)
    }

    func addMetadata(_ metadata: [String: Any]) async throws {
        try await builder.addMetadata(metadata)
    }

    func endCollection(at date: Date) async throws {
        try await builder.endCollection(at: date)
    }

    func finishWorkout() async throws -> Bool {
        workout = try await builder.finishWorkout()
        return workout != nil
    }

    func finishRoute(_ locations: [CLLocation], metadata: [String: Any]) async throws {
        guard let workout else { return }
        let routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: .local())
        try await routeBuilder.insertRouteData(locations)
        _ = try await routeBuilder.finishRoute(with: workout, metadata: metadata)
    }
}

/// Why a workout did not reach Health, when the reason is this app's to give.
/// ``HikeWorkoutExport/write(_:with:filingInto:)`` sorts each into what is
/// still owed.
nonisolated enum HikeWorkoutFailure: Error, Equatable {
    /// The hiker does not let this app write workouts. Their answer, so a write
    /// refused it is owed no more.
    case notAuthorized
    /// The question could not be put: a request the system could not show, as
    /// in the background, leaves it open. Not an answer, so the walk stays
    /// owed.
    case notDetermined
    /// The walk is longer than Health takes, and always will be.
    case tooLong
}
