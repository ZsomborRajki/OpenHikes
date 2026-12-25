//
//  RecordingEnduranceWalk.swift
//  OpenHikesTests
//
//  The simulated hike `RecordingEnduranceTests.swift` drives, and the
//  tolerances it holds the pipeline to.
//
//  Every generated fix is one ``RecordingFixPolicy`` accepts, so that
//  "delivered" and "accepted" are the same number, and a shortfall is a dropped
//  fix.
//

import CoreLocation
import Foundation
import OpenHikesData

// MARK: - The simulated walk

enum Endurance {
    static let secondsPerHour: TimeInterval = 3600
    /// Long enough that the journal is written thousands of times and the
    /// trace is more than twenty times the widget's budget.
    static let hours = 6.0
    /// The recording is reconciled against the journal once per simulated hour,
    /// which also keeps the serial queue from buffering the entire hike.
    static let segments = 6

    /// CoreLocation's cadence while the hiker is moving.
    static let movingInterval: TimeInterval = 5
    /// ...and while they are standing still. Beyond
    /// ``RecordingFixPolicy/maximumInterval``, which is what admits a fix that
    /// has not moved.
    static let stoppedInterval: TimeInterval = 15

    /// 6.0–7.2 m every 5 s is 1.2–1.44 m/s: a walking pace, above the 5 m
    /// displacement gate this accuracy gives and below
    /// ``RecordingFixPolicy/maximumSpeed``.
    static let minimumStepMeters = 6.0
    static let maximumStepMeters = 7.2

    /// GPS noise while standing still. Under a metre, so that the first moving
    /// fix after a stop still clears the 5 m gate from wherever the noise left
    /// the hiker.
    static let wanderMeters = 0.8

    static let stopCount = 3
    static let stopSeconds: TimeInterval = 6 * 60

    static let horizontalAccuracy: CLLocationAccuracy = 8
    static let verticalAccuracy: CLLocationAccuracy = 5

    static let originLatitude = 47.63
    static let originLongitude = 12.86
    static let initialBearingDegrees = 20.0
    static let maximumTurnDegrees = 6.0

    static let baseAltitudeMeters = 620.0
    static let altitudeAmplitudeMeters = 45.0
    static let altitudeCycles = 3.0

    static let metersPerDegreeLatitude = 111_320.0
    static let metersPerDegreeLongitude = metersPerDegreeLatitude
        * cos(originLatitude * .pi / 180)

    static let degreesPerTurn = 360.0
}

/// One fix of the simulated walk, without a timestamp: each is stamped from
/// the test clock as it is handed over, because ``LocationFixPolicy`` refuses
/// an old one.
struct EnduranceStep {
    let interval: TimeInterval
    let latitude: Double
    let longitude: Double
    let altitude: Double
    let course: CLLocationDirection
    let speed: CLLocationSpeed

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    func location(at timestamp: Date) -> CLLocation {
        CLLocation(
            coordinate: coordinate,
            altitude: altitude,
            horizontalAccuracy: Endurance.horizontalAccuracy,
            verticalAccuracy: Endurance.verticalAccuracy,
            course: course,
            speed: speed,
            timestamp: timestamp
        )
    }
}

/// A deterministic walk: a meandering climb-and-descend with three stops.
struct EnduranceWalk {
    let seed: UInt64
    let steps: [EnduranceStep]
    /// The metres between consecutive generated positions, every leg counted.
    /// Summed from the coordinates and not from the offsets that made them, so
    /// that it does not repeat the generator's arithmetic.
    let plannedDistanceMeters: Double
    /// Where in ``steps`` the hiker was standing still.
    let stopRanges: [Range<Int>]

    init(
        hours: Double = Endurance.hours,
        seed: UInt64 = SeededGenerator.defaultSeed
    ) {
        var builder = Builder(hours: hours, seed: seed)
        builder.walk()
        self.seed = seed
        steps = builder.steps
        stopRanges = builder.stopRanges
        plannedDistanceMeters = zip(builder.steps, builder.steps.dropFirst())
            .reduce(0.0) { total, pair in
                total + RouteGeometry.distanceMeters(
                    from: pair.0.coordinate,
                    to: pair.1.coordinate
                )
            }
    }

    private struct Builder {
        let hours: Double
        var steps: [EnduranceStep] = []
        var stopRanges: [Range<Int>] = []

        private var rng: SeededGenerator
        private var easting = 0.0
        private var northing = 0.0
        private var bearing = Endurance.initialBearingDegrees
        private var elapsed = 0.0

        init(hours: Double, seed: UInt64) {
            self.hours = hours
            rng = SeededGenerator(seed: seed)
        }

        mutating func walk() {
            let total = hours * Endurance.secondsPerHour
            let between = total / Double(Endurance.stopCount + 1)
            var nextStop = between
            var taken = 0
            while elapsed < total {
                if taken < Endurance.stopCount, elapsed >= nextStop {
                    rest()
                    taken += 1
                    nextStop += between
                    continue
                }
                pace()
            }
        }

        private mutating func pace() {
            let distance = Double.random(
                in: Endurance.minimumStepMeters...Endurance.maximumStepMeters,
                using: &rng
            )
            bearing += Double.random(
                in: -Endurance.maximumTurnDegrees...Endurance.maximumTurnDegrees,
                using: &rng
            )
            let radians = bearing * .pi / 180
            easting += distance * sin(radians)
            northing += distance * cos(radians)
            elapsed += Endurance.movingInterval
            append(
                offsetEasting: 0,
                offsetNorthing: 0,
                speed: distance / Endurance.movingInterval,
                isMoving: true
            )
        }

        private mutating func rest() {
            let start = steps.count
            var rested = 0.0
            while rested < Endurance.stopSeconds {
                rested += Endurance.stoppedInterval
                elapsed += Endurance.stoppedInterval
                let angle = Double.random(in: 0...(2 * .pi), using: &rng)
                let radius = Double.random(in: 0...Endurance.wanderMeters, using: &rng)
                append(
                    offsetEasting: radius * cos(angle),
                    offsetNorthing: radius * sin(angle),
                    speed: 0,
                    isMoving: false
                )
            }
            stopRanges.append(start..<steps.count)
        }

        private mutating func append(
            offsetEasting: Double,
            offsetNorthing: Double,
            speed: CLLocationSpeed,
            isMoving: Bool
        ) {
            let progress = elapsed / (hours * Endurance.secondsPerHour)
            steps.append(
                EnduranceStep(
                    interval: isMoving
                        ? Endurance.movingInterval
                        : Endurance.stoppedInterval,
                    latitude: Endurance.originLatitude
                        + (northing + offsetNorthing) / Endurance.metersPerDegreeLatitude,
                    longitude: Endurance.originLongitude
                        + (easting + offsetEasting) / Endurance.metersPerDegreeLongitude,
                    altitude: Endurance.baseAltitudeMeters
                        + Endurance.altitudeAmplitudeMeters
                        * sin(progress * Endurance.altitudeCycles * 2 * .pi),
                    course: bearing.truncatingRemainder(
                        dividingBy: Endurance.degreesPerTurn
                    ),
                    speed: speed
                )
            )
        }
    }
}

// MARK: - Tolerances

enum EnduranceExpectation {
    /// The live accumulator and the journal replay run the same arithmetic over
    /// the same points in the same order, so this is only slack for a reordered
    /// addition.
    static let replayToleranceMeters = 0.001

    /// The accumulator freezes distance for a stationary window and resumes with
    /// the straight line from its anchor, so it comes in under the sum of every
    /// leg. Three stops cost well under a hundred metres of a 26 km walk.
    static let underCountFraction = 0.03
    /// More than that sum is double counting: this is floating-point slack.
    static let overCountMeters = 1.0

    /// The profile's climb and the recorder's live one are counted by one rule
    /// (`ElevationAccumulator`), but the profile's altitudes have been through
    /// the journal's `Float` field.
    static let elevationToleranceMeters = 2.0

    /// ``RouteProfile`` sums every leg, so it is longer than the accumulator's
    /// distance by what the stops wandered: 41 m of a 26 km walk on the default
    /// seed. A percent leaves room for another seed and still catches a profile
    /// of a different route.
    static let profileExcessFraction = 0.01

    static let widgetPolylineBudget = 180
    /// The decimated polyline is a stride over the trace, so its extent can fall
    /// a little short of the full route's.
    static let boundingBoxToleranceMeters = 60.0
}
