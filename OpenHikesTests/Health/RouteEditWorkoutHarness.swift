//
//  RouteEditWorkoutHarness.swift
//  OpenHikesTests
//
//  A hike this phone wrote to Health, for the suites about the workout an
//  edit of its line replaces.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
struct RouteEditWorkoutHarness {
    private enum Line {
        static let start: TimeInterval = 1_750_000_000
        static let latitude = 47.63
        static let longitude = 12.86
        static let spacing = 0.001
        static let pointCount = 11
        static let baseElevation: Double = 600
        static let climbPerPoint: Double = 5
        static let trimmedCount = 7
    }

    static let start = Date(timeIntervalSince1970: Line.start)
    static let secondsPerPoint: TimeInterval = 60

    /// The line the hike was saved with.
    static let route: [RouteCoordinate] = (0..<Line.pointCount).map { index in
        RouteCoordinate(
            latitude: Line.latitude + Double(index) * Line.spacing,
            longitude: Line.longitude,
            elevation: Line.baseElevation + Double(index) * Line.climbPerPoint,
            timestamp: start.addingTimeInterval(Double(index) * secondsPerPoint)
        )
    }

    /// Its first seven points.
    static let trimmed = Array(route.prefix(Line.trimmedCount))

    let container: ModelContainer
    let hike: Hike
    let writer = StubWorkoutWriter()
    let queue = HikeWorkoutQueue()
    let defaults: UserDefaults

    init(savesToHealth: Bool = true, wroteToHealth: Bool = true) throws {
        container = try Fixture.modelContainer()
        hike = Fixture.hike(in: container.mainContext, route: Self.route)
        defaults = try #require(UserDefaults(suiteName: "RouteEditWorkoutHarness-\(UUID().uuidString)"))
        defaults.set(savesToHealth, forKey: SettingsSwitch.saveHikesToHealth.key)
        if wroteToHealth {
            try HikeLocalState.forHike(hike.id, in: container.mainContext).wroteToHealth = true
        }
        try container.mainContext.save()
    }

    var health: RouteEditWorkout.Health {
        health(writing: writer)
    }

    func health(writing writer: any HikeWorkoutWriting) -> RouteEditWorkout.Health {
        RouteEditWorkout.Health(writer: writer, queue: queue, container: container, defaults: defaults) { .idle }
    }

    /// Where *Edit Route* saves the hike, asking this harness's Health.
    var destination: RouteTrimSession.Destination {
        RouteTrimSession.Destination(hike: hike, context: container.mainContext, health: health) { Self.route }
    }
}
