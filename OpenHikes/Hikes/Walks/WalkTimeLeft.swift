//
//  WalkTimeLeft.swift
//  OpenHikes
//
//  How long the rest of a followed trail takes.
//
//  The way ahead, its distance and its climb, is timed by the signposts' rule
//  (DIN 33466, ``WalkingTimeEstimate``). Once the walk has covered enough to
//  say, that is scaled by how the hiker's active time compares with the same
//  rule over what they have walked, within ``paceFactorBounds``.
//
//  - With no heights and no calibrated pace the answer is `nil`: the flat
//    pace alone is out by a factor of two on an alpine route.
//  - The way ahead runs from the hiker to the end the walk is going for,
//    whichever way the line is stored. It is not the ground not yet covered:
//    a hiker who turned back has the way back ahead, and nothing beyond the
//    turn. Towards the stored start, the line's climbs are descents.
//  - Which end that is comes from ``TrailWalkCoverage/direction``. Until the
//    matches have said, the ground covered is taken to be behind the hiker.
//  - The pace is measured over the stretches as they were walked, so one
//    walked there and back counts twice, as its time does.
//  - Every line is timed on foot, one drawn for cycling too: a saved line
//    keeps no travel mode.
//

import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum WalkTimeLeft {
    /// How much of the route a walk has to have covered before its own pace is
    /// trusted.
    static let calibrationMeters = 1000.0
    /// How long it has to have been walking: a kilometer in four minutes is a
    /// downhill jog, not a pace.
    static let calibrationSeconds: TimeInterval = 15 * 60
    /// How far the hiker's own pace may move the estimate: a sprint or a rest
    /// on the first stretch says little about the rest.
    static let paceFactorBounds = 0.5...2.0

    /// Seconds to the end the walk is going for, or `nil` when there is nothing
    /// honest to say.
    ///
    /// - Parameter position: where the hiker was last matched, in meters along
    ///   the route.
    static func seconds(
        profile: RouteProfile,
        position: Double,
        coverage: TrailWalkCoverage,
        activeSeconds: TimeInterval
    ) -> TimeInterval? {
        let remainingMeters = metersAhead(
            position: position,
            coverage: coverage,
            routeMeters: profile.totalDistanceMeters
        )
        guard remainingMeters.isFinite, remainingMeters > 0 else { return nil }
        let ahead = climbAhead(profile: profile, position: position, coverage: coverage)
        let pace = paceFactor(profile: profile, coverage: coverage, activeSeconds: activeSeconds)
        guard ahead != nil || pace != nil else { return nil }
        let signposts = signpostSeconds(meters: remainingMeters, climb: ahead)
        return signposts * (pace ?? 1)
    }

    /// Halfway along the way ahead, in meters along the route: where the map
    /// stands the time left, on the ground it times.
    static func midwayAhead(position: Double, coverage: TrailWalkCoverage, routeMeters: Double) -> Double {
        let ahead = metersAhead(position: position, coverage: coverage, routeMeters: routeMeters)
        return isGoingToStart(position: position, coverage: coverage, routeMeters: routeMeters)
            ? position - ahead / 2
            : position + ahead / 2
    }

    /// What the line climbs and drops over the way ahead, as the hiker will
    /// meet it, or `nil` with no heights there.
    static func climbAhead(
        profile: RouteProfile,
        position: Double,
        coverage: TrailWalkCoverage
    ) -> (gainMeters: Double, lossMeters: Double)? {
        isGoingToStart(position: position, coverage: coverage, routeMeters: profile.totalDistanceMeters)
            ? profile.climb(from: 0, to: position).map { ($0.lossMeters, $0.gainMeters) }
            : profile.climb(from: position, to: profile.totalDistanceMeters)
    }

    /// How far it is along the route from `position` to the end the walk is
    /// going for.
    static func metersAhead(position: Double, coverage: TrailWalkCoverage, routeMeters: Double) -> Double {
        max(0, isGoingToStart(position: position, coverage: coverage, routeMeters: routeMeters)
            ? position
            : routeMeters - position)
    }

    /// Whether the end the walk is going for is the route's stored start.
    static func isGoingToStart(position: Double, coverage: TrailWalkCoverage, routeMeters: Double) -> Bool {
        coverage.direction.map { $0 == .towardsStart }
            ?? isReversed(position: position, covered: coverage.ranges, routeMeters: routeMeters)
    }

    /// How this walk compares with the signposts so far, as a factor on their
    /// time, or `nil` until it is calibrated.
    static func paceFactor(
        profile: RouteProfile,
        coverage: TrailWalkCoverage,
        activeSeconds: TimeInterval
    ) -> Double? {
        let walkedMeters = coverage.walkedMeters
        guard walkedMeters >= calibrationMeters,
              activeSeconds >= calibrationSeconds else { return nil }
        let expected = signpostSeconds(meters: walkedMeters, climb: profile.climb(walking: coverage))
        guard expected > 0 else { return nil }
        return min(max(activeSeconds / expected, paceFactorBounds.lowerBound), paceFactorBounds.upperBound)
    }

    private static func signpostSeconds(
        meters: Double,
        climb: (gainMeters: Double, lossMeters: Double)?
    ) -> TimeInterval {
        WalkingTimeEstimate.seconds(
            distanceMeters: meters,
            ascentMeters: climb?.gainMeters ?? 0,
            descentMeters: climb?.lossMeters ?? 0
        )
    }

    /// The guess until ``TrailWalkCoverage/direction`` can say. More coverage
    /// beyond the hiker than before them means they came from the far end. With
    /// none, the nearer end is where they set off from.
    static func isReversed(position: Double, covered: [ClosedRange<Double>], routeMeters: Double) -> Bool {
        var behind = 0.0
        var beyond = 0.0
        for stretch in covered {
            behind += max(0, min(stretch.upperBound, position) - stretch.lowerBound)
            beyond += max(0, stretch.upperBound - max(stretch.lowerBound, position))
        }
        guard behind == beyond else { return beyond > behind }
        return position > routeMeters / 2
    }
}
