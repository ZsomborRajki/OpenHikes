//
//  JunctionAnnouncer.swift
//  OpenHikesShared
//
//  When to say what about the next junction, given where along the trail the
//  hiker now is. The phone speaks and the watch taps, and both ask this.
//
//  - Two cues a junction: one ahead, with the distance, and one a few steps
//    before it. Each is said once per junction and direction, until the hiker
//    has gone well away from it.
//  - Nothing is said until the matches, or the caller, have said which way
//    the hiker is going.
//  - Only the nearest junction ahead is considered, and one whose second cue
//    has been said holds the next back until it is reached. Otherwise the
//    next one's turn would be heard, and taken, at this fork.
//

import Foundation

public struct JunctionCue: Equatable, Sendable {
    public let junctionIndex: Int
    public let maneuver: JunctionManeuver
    /// `nil` for the second cue, which is said at the junction.
    public let metersAhead: Double?

    public init(junctionIndex: Int, maneuver: JunctionManeuver, metersAhead: Double?) {
        self.junctionIndex = junctionIndex
        self.maneuver = maneuver
        self.metersAhead = metersAhead
    }

    /// The distance as it is said: to the nearest ten meters or fifty feet, and
    /// never less than one step. A closer figure would be wrong by the time it
    /// had been said.
    public func roundedDistance(locale: Locale = .autoupdatingCurrent) -> Measurement<UnitLength>? {
        guard let metersAhead, metersAhead.isFinite else { return nil }
        let imperial = WidgetFormat.prefersImperialRoadUnits(in: locale)
        let unit: UnitLength = imperial ? .feet : .meters
        let step: Double = imperial ? Self.imperialStepFeet : Self.metricStepMeters
        let value = Measurement(value: metersAhead, unit: UnitLength.meters).converted(to: unit).value
        return Measurement(value: max(step, (value / step).rounded() * step), unit: unit)
    }

    /// For a sentence that is read aloud: "150 meters", "500 feet".
    public func spokenDistance(locale: Locale = .autoupdatingCurrent) -> String? {
        roundedDistance(locale: locale)?.formatted(.measurement(width: .wide, usage: .asProvided).locale(locale))
    }

    /// For a screen: "150 m".
    public func shortDistance(locale: Locale = .autoupdatingCurrent) -> String? {
        roundedDistance(locale: locale)?
            .formatted(.measurement(width: .abbreviated, usage: .asProvided).locale(locale))
    }

    private static let metricStepMeters: Double = 10
    private static let imperialStepFeet: Double = 50
}

public struct JunctionAnnouncer: Sendable, Equatable {
    /// How far before a junction its first cue is said: about two minutes'
    /// walk.
    public static let aheadMeters: Double = 150
    /// Closer than this the first cue is not said: the second follows in
    /// seconds.
    public static let aheadFloorMeters: Double = 70
    /// How far before a junction the second cue is said: close enough that it
    /// is the one in front of the hiker, not the one after it.
    public static let imminentMeters: Double = 30
    /// How far past a junction its second cue may still be said, for a fix that
    /// arrives a step late.
    public static let passedMeters: Double = 10
    /// How far the matches must move one way to say the hiker is going that
    /// way. Shorter is GPS wandering round one spot.
    public static let directionStepMeters: Double = 10
    /// How far back from the furthest point reached the matches must come to
    /// say the hiker has turned round. One fix can be this far out at a
    /// standstill, so it takes ``reversalFixes`` in a row: a wrong turn read
    /// here gives a hiker at a fork the other direction's advice.
    public static let reversalMeters: Double = 30
    public static let reversalFixes = 2
    /// Further than this between two matches is the match jumping, at a loop's
    /// start or where a hiker joins the trail again, and says nothing about
    /// which way they walk.
    public static let jumpMeters: Double = 100
    /// How far from a junction a hiker has to be, either way, for a later pass
    /// to be announced again.
    public static let rearmMeters: Double = 250
    /// How far apart two reads of the same line may put one junction: Overpass
    /// gives its nodes to seven decimal places and the squares to six.
    public static let sameJunctionMeters: Double = 1

    /// Ordered by distance.
    public let junctions: [TrailJunction]
    /// `nil` until it is known.
    public private(set) var direction: RouteTravelDirection?
    /// Where the direction was last decided, and then the furthest point
    /// reached going that way.
    private var anchorMeters: Double?
    private var lastMatchMeters: Double?
    private var reversalRun = 0
    private var spoken: [SpokenKey: Stage] = [:]

    private struct SpokenKey: Hashable, Sendable {
        let index: Int
        let direction: RouteTravelDirection
    }

    /// In the order they are said.
    private enum Stage: Sendable, Comparable {
        case ahead
        case imminent
    }

    /// - Parameter direction: which way the hiker is already known to be going,
    ///   or `nil` to wait for the matches to say.
    public init(junctions: [TrailJunction], direction: RouteTravelDirection? = nil) {
        self.junctions = junctions.sorted { $0.distanceMeters < $1.distanceMeters }
        self.direction = direction
    }

    /// Takes the hiker's position along the line and answers the cue due now,
    /// if any. Nothing is said to a hiker off the trail.
    public mutating func advance(to distanceMeters: Double, isOnTrail: Bool) -> JunctionCue? {
        guard isOnTrail, distanceMeters.isFinite else { return nil }
        updateDirection(at: distanceMeters)
        rearm(around: distanceMeters)
        guard let direction else { return nil }
        guard let (index, ahead) = nextPending(from: distanceMeters, traveling: direction),
              let maneuver = junctions[index].maneuver(traveling: direction)
        else { return nil }
        let key = SpokenKey(index: index, direction: direction)
        if ahead <= Self.imminentMeters {
            spoken[key] = .imminent
            return JunctionCue(junctionIndex: index, maneuver: maneuver, metersAhead: nil)
        }
        guard ahead > Self.aheadFloorMeters, spoken[key] == nil else { return nil }
        spoken[key] = .ahead
        return JunctionCue(junctionIndex: index, maneuver: maneuver, metersAhead: ahead)
    }

    /// Forgets where the hiker was, but not the direction or what has been
    /// said, for a hiker who may have been carried somewhere while nothing was
    /// matched.
    public mutating func forgetPosition() {
        anchorMeters = nil
        lastMatchMeters = nil
        reversalRun = 0
    }

    /// This announcer with `junctions` in place of its own, for the same line
    /// read again over more of its graph. What has been said stays said about
    /// each junction at the same distance.
    public func replacingJunctions(with junctions: [TrailJunction]) -> Self {
        var replaced = Self(junctions: junctions, direction: direction)
        replaced.anchorMeters = anchorMeters
        replaced.lastMatchMeters = lastMatchMeters
        replaced.reversalRun = reversalRun
        for (key, stage) in spoken {
            guard let index = replaced.index(ofJunctionAt: self.junctions[key.index].distanceMeters) else { continue }
            let replacedKey = SpokenKey(index: index, direction: key.direction)
            replaced.spoken[replacedKey] = max(replaced.spoken[replacedKey] ?? stage, stage)
        }
        return replaced
    }

    private func index(ofJunctionAt distance: Double) -> Int? {
        let offset = { (index: Int) in abs(junctions[index].distanceMeters - distance) }
        return junctions.indices
            .filter { offset($0) <= Self.sameJunctionMeters }
            .min { offset($0) < offset($1) }
    }

    private mutating func updateDirection(at distance: Double) {
        defer { lastMatchMeters = distance }
        guard let anchor = anchorMeters, let last = lastMatchMeters,
              abs(distance - last) <= Self.jumpMeters
        else {
            anchorMeters = distance
            reversalRun = 0
            return
        }
        guard let direction else {
            let step = distance - anchor
            if step >= Self.directionStepMeters {
                direction = .towardsEnd
                anchorMeters = distance
            } else if step <= -Self.directionStepMeters {
                direction = .towardsStart
                anchorMeters = distance
            }
            return
        }
        let back = direction == .towardsEnd ? anchor - distance : distance - anchor
        guard back > 0 else {
            anchorMeters = distance
            reversalRun = 0
            return
        }
        reversalRun = back >= Self.reversalMeters ? reversalRun + 1 : 0
        guard reversalRun >= Self.reversalFixes else { return }
        self.direction = direction == .towardsEnd ? .towardsStart : .towardsEnd
        anchorMeters = distance
        reversalRun = 0
    }

    private mutating func rearm(around distance: Double) {
        spoken = spoken.filter { key, _ in
            abs(junctions[key.index].distanceMeters - distance) <= Self.rearmMeters
        }
    }

    /// The nearest junction ahead within ``aheadMeters`` with something to say
    /// and its second cue still to come. `nil` while one whose second cue has
    /// been said is still ahead.
    private func nextPending(
        from distance: Double,
        traveling direction: RouteTravelDirection
    ) -> (index: Int, ahead: Double)? {
        let indices: [Int] = switch direction {
        case .towardsEnd: Array(junctions.indices)
        case .towardsStart: junctions.indices.reversed()
        }
        for index in indices {
            let junction = junctions[index]
            let ahead = direction == .towardsEnd
                ? junction.distanceMeters - distance
                : distance - junction.distanceMeters
            guard ahead > -Self.passedMeters else { continue }
            guard ahead <= Self.aheadMeters else { return nil }
            guard junction.maneuver(traveling: direction) != nil else { continue }
            if spoken[SpokenKey(index: index, direction: direction)] == .imminent {
                // Said, but not yet reached.
                guard ahead <= 0 else { return nil }
                continue
            }
            return (index, ahead)
        }
        return nil
    }
}
