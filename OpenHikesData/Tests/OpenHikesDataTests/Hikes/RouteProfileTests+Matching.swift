//
//  RouteProfileTests+Matching.swift
//  OpenHikesDataTests
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared
import RealModule
import Testing

extension RouteProfileTests {

    // MARK: Auto-follow (position → distance)

    @Test("a fix on the trail matches at the right distance and reads as on-route")
    func matchOnTrail() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let target = profile.coordinates[3]
        let match = try #require(profile.nearestPoint(to: target))
        #expect(match.offRouteMeters < 1)
        #expect(match.offRouteMeters <= RouteProfile.followMatchThresholdMeters)
        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[3], absoluteTolerance: 0.001))
    }

    /// A fix that's near the trail but not on a vertex still has to match —
    /// this is the ordinary case while walking, and the reported offset is
    /// what auto-follow gates on.
    @Test("a fix beside the trail still matches, with an honest offset")
    func matchBesideTrail() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let vertex = profile.coordinates[2]
        // ~28 m east of the third vertex.
        let nearby = CLLocationCoordinate2D(latitude: vertex.latitude, longitude: vertex.longitude + 0.00032)
        let match = try #require(profile.nearestPoint(to: nearby))
        #expect(match.offRouteMeters > 10)
        #expect(match.offRouteMeters < RouteProfile.followMatchThresholdMeters)
    }

    @Test("the midpoint of a sparse segment matches the segment, not an endpoint")
    func sparseSegmentMidpoint() throws {
        let route = [
            RouteCoordinate(latitude: 47.63, longitude: 12.86),
            RouteCoordinate(latitude: 47.63, longitude: 12.87),
        ]
        let profile = RouteProfile(route: route)
        let total = try #require(profile.distances.last)
        let match = try #require(
            profile.nearestPoint(to: CLLocationCoordinate2D(latitude: 47.63, longitude: 12.865))
        )

        #expect(match.offRouteMeters < 1)
        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: total / 2, absoluteTolerance: 1))
        #expect(match.offRouteMeters <= RouteProfile.followMatchThresholdMeters)
    }

    @Test("a fix beside the middle of a sparse segment reports its perpendicular offset")
    func sparseSegmentOffset() throws {
        let route = [
            RouteCoordinate(latitude: 47.63, longitude: 12.86),
            RouteCoordinate(latitude: 47.63, longitude: 12.87),
        ]
        let profile = RouteProfile(route: route)
        let fix = CLLocationCoordinate2D(
            latitude: 47.63 + 30 / 111_320,
            longitude: 12.865
        )
        let match = try #require(profile.nearestPoint(to: fix))

        #expect(match.offRouteMeters > 25)
        #expect(match.offRouteMeters < 35)
    }

    @Test("segment matching and interpolation take the short path across the antimeridian")
    func antimeridianSegment() throws {
        let route = Fixture.antimeridianRoute.map(RouteCoordinate.init)
        let profile = RouteProfile(route: route)
        let total = try #require(profile.distances.last)
        let match = try #require(
            profile.nearestPoint(to: CLLocationCoordinate2D(latitude: -17.705, longitude: 180))
        )
        let resolved = try #require(profile.coordinate(atDistance: match.distanceAlongRoute))

        #expect(match.offRouteMeters < 10)
        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: total / 2, absoluteTolerance: 20))
        #expect(abs(resolved.longitude).isApproximatelyEqual(to: 180, absoluteTolerance: 0.01))
    }

    /// Off the trail, the *caller* decides — the profile still returns its
    /// best match, but with an offset far past the threshold so auto-follow
    /// (and the widget feed) drop it.
    @Test("a fix far from the trail reports an offset past the follow threshold")
    func matchOffTrail() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let far = CLLocationCoordinate2D(latitude: 37.3350, longitude: -122.0200) // ~900 m east
        let match = try #require(profile.nearestPoint(to: far))
        #expect(match.offRouteMeters > RouteProfile.followMatchThresholdMeters)
    }

    /// The reason `nearestPoint` takes a reference distance at all: on a loop,
    /// the start and the finish are the same place, so a fix near the junction
    /// is genuinely ambiguous. Without continuity, ordinary GPS jitter can
    /// throw the tracker a full lap; with it, the match stays where the
    /// hiker actually is.
    @Test("continuity keeps a loop's start and finish from swapping places")
    func loopContinuity() throws {
        let profile = RouteProfile(route: Fixture.loopRoute)
        let total = try #require(profile.distances.last)
        let junction = profile.coordinates[0]

        // Unanchored, the junction is ambiguous by construction — so it
        // resolves to the beginning of the loop rather than to whichever of
        // the two passes happens to be sampled nearer.
        let unanchored = try #require(profile.nearestPoint(to: junction))
        #expect(unanchored.offRouteMeters < 1)
        #expect(unanchored.distanceAlongRoute < total * 0.05)

        // Just set off: the match belongs at the beginning of the loop.
        let starting = try #require(profile.nearestPoint(to: junction, near: 0))
        #expect(starting.distanceAlongRoute < total * 0.05)

        // Nearly home: the same coordinate now belongs at the end of it.
        let finishing = try #require(profile.nearestPoint(to: junction, near: total))
        #expect(finishing.distanceAlongRoute > total * 0.95)
    }

    /// The first fix of a hike has no previous match to be continuous with,
    /// and on a trail that returns along its outbound leg every point has a
    /// twin that projects onto the route just as well. Left to the raw
    /// closest segment, which of the two won came down to which leg the GPX
    /// sampled a fraction of a metre nearer — so a hiker who had just set
    /// off was placed at the finish about half the time, and the continuity
    /// reference then held them there for the rest of the hike.
    @Test("an unanchored fix at the trailhead starts the hike, not finishes it")
    func outAndBackStartsAtTheStart() throws {
        let profile = RouteProfile(route: Fixture.outAndBackRoute)
        let total = try #require(profile.distances.last)
        // The return leg's own trailhead point: the closest segment to it is
        // the *last* one, by about three quarters of a metre.
        let trailhead = try #require(profile.coordinates.last)

        let match = try #require(profile.nearestPoint(to: trailhead))

        #expect(match.distanceAlongRoute < total * 0.05, "just set off — not nearly home")
        #expect(match.offRouteMeters < 2, "and the offset still describes the point returned")
    }

    /// The start bias only breaks ties, exactly as continuity only breaks
    /// ties: a fix genuinely up the trail belongs up the trail.
    @Test("preferring the start doesn't drag a match back to it")
    func startBiasOnlyBreaksTies() throws {
        let profile = RouteProfile(route: Fixture.outAndBackRoute)
        let match = try #require(profile.nearestPoint(to: profile.coordinates[5]))

        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[5], absoluteTolerance: 1))
        #expect(match.offRouteMeters < 1)
    }

    /// Preferring the start is only an assumption, and it's the wrong one for
    /// a hiker who opens the app already on the way back. Their course is
    /// the evidence that settles it: the outbound leg runs north here and the
    /// return leg runs south, so a hiker heading south is on the return leg
    /// however well the outbound one also fits their position.
    @Test("a heading decides which leg of an out-and-back a fix is on")
    func headingPicksTheLeg() throws {
        let profile = RouteProfile(route: Fixture.outAndBackRoute)
        let total = try #require(profile.distances.last)
        // A point on the return leg, about four fifths of the way round.
        let onTheWayBack = profile.coordinates[30]
        let expected = profile.distances[30]

        let walkingBack = try #require(profile.nearestPoint(to: onTheWayBack, heading: 180))
        #expect(walkingBack.distanceAlongRoute.isApproximatelyEqual(to: expected, absoluteTolerance: 1))
        #expect(walkingBack.distanceAlongRoute > total / 2, "on the return leg, so past halfway")

        // The same coordinate walked the other way is the outbound leg's.
        let walkingOut = try #require(profile.nearestPoint(to: onTheWayBack, heading: 0))
        #expect(walkingOut.distanceAlongRoute < total / 2)

        // And with no course to go on it falls back to the start assumption.
        let standingStill = try #require(profile.nearestPoint(to: onTheWayBack))
        #expect(standingStill.distanceAlongRoute < total / 2)
    }

    @Test("heading comparison wraps cleanly across north")
    func headingWrapsAcrossNorth() throws {
        let profile = RouteProfile(route: Fixture.outAndBackRoute)
        let total = try #require(profile.distances.last)
        let coordinate = profile.coordinates[8]

        let justWestOfNorth = try #require(
            profile.nearestPoint(to: coordinate, heading: 359)
        )
        let justEastOfNorth = try #require(
            profile.nearestPoint(to: coordinate, heading: 1)
        )

        #expect(justWestOfNorth.distanceAlongRoute < total / 2)
        #expect(justEastOfNorth.distanceAlongRoute < total / 2)
        #expect(
            justWestOfNorth.distanceAlongRoute.isApproximatelyEqual(
                to: justEastOfNorth.distanceAlongRoute,
                absoluteTolerance: 1
            )
        )
    }

    /// The percentage the hiker actually sees, end to end: the same fix that
    /// reads as a fifth of the way along the trail while walking out reads as
    /// four fifths while walking home.
    @Test("progress follows the leg the heading picked")
    func progressFollowsTheHeading() throws {
        let profile = RouteProfile(route: Fixture.outAndBackRoute)
        let onTheWayBack = profile.coordinates[30]

        let out = try #require(profile.nearestPoint(to: onTheWayBack, heading: 0))
        let back = try #require(profile.nearestPoint(to: onTheWayBack, heading: 180))
        let outbound = try #require(profile.fractionComplete(atDistance: out.distanceAlongRoute))
        let returning = try #require(profile.fractionComplete(atDistance: back.distanceAlongRoute))

        #expect(
            (outbound + returning).isApproximatelyEqual(to: 1, absoluteTolerance: 0.02),
            "mirrored legs, so the two read as complements"
        )
        #expect(returning > 0.5 && outbound < 0.5)
    }

    /// A course perpendicular to the trail — a hiker crossing it, or a
    /// receiver reporting nonsense — matches neither leg. Rejecting every
    /// candidate would leave nothing to return, so the start assumption takes
    /// over rather than the match failing.
    @Test("a heading that agrees with no leg falls back to the start")
    func headingThatAgreesWithNothing() throws {
        let profile = RouteProfile(route: Fixture.outAndBackRoute)
        let total = try #require(profile.distances.last)
        let onTheWayBack = profile.coordinates[30]

        let match = try #require(profile.nearestPoint(to: onTheWayBack, heading: 90))
        #expect(match.distanceAlongRoute < total / 2)
        #expect(match.offRouteMeters < 2)
    }

    /// Direction of travel seeds the match; it does not get to overrule an
    /// established one. A hiker who stops at the turning point and steps a
    /// few metres back down the trail to look at something has not started
    /// the return leg, and their tracker shouldn't say they have.
    @Test("a heading doesn't overrule continuity once there's a match")
    func headingDoesNotOverruleContinuity() throws {
        let profile = RouteProfile(route: Fixture.outAndBackRoute)
        let total = try #require(profile.distances.last)
        let outbound = profile.coordinates[15]

        // Facing back down the trail, but anchored to the outbound leg.
        let match = try #require(
            profile.nearestPoint(to: outbound, near: profile.distances[15], heading: 180)
        )
        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[15], absoluteTolerance: 1))
        #expect(match.distanceAlongRoute < total / 2, "still on the way out")
    }

    @Test("an anchored match searches only a bounded route-distance window")
    func anchoredMatchUsesBoundedWindow() throws {
        let route = (0..<18_000).map { index in
            RouteCoordinate(
                latitude: 47.63 + Double(index) * 0.00001,
                longitude: 12.86
            )
        }
        let profile = RouteProfile(route: route)
        let targetIndex = 9000
        let reference = profile.distances[targetIndex]
        let candidateRange = profile.candidateSegmentRange(near: reference)

        #expect(candidateRange.count < route.count / 4)
        #expect(candidateRange.contains(targetIndex))

        let match = try #require(
            profile.nearestPoint(
                to: profile.coordinates[targetIndex],
                near: reference
            )
        )
        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: reference, absoluteTolerance: 1))
    }

    @Test("an anchored match falls back globally after a large relocation")
    func anchoredMatchFallsBackAfterRelocation() throws {
        let route = (0..<4000).map { index in
            RouteCoordinate(
                latitude: 47.63 + Double(index) * 0.00001,
                longitude: 12.86
            )
        }
        let profile = RouteProfile(route: route)
        let targetIndex = 3800

        let match = try #require(
            profile.nearestPoint(
                to: profile.coordinates[targetIndex],
                near: 0
            )
        )
        #expect(
            match.distanceAlongRoute.isApproximatelyEqual(
                to: profile.distances[targetIndex],
                absoluteTolerance: RouteProfile.tieBreakToleranceMeters + 1
            )
        )
    }

    /// …and once a match exists on the return leg, continuity keeps it there
    /// rather than letting the fix snap to its outbound twin, so progress
    /// counts up rather than back down the outbound leg.
    @Test("continuity follows an out-and-back around its turn")
    func outAndBackFollowsTheReturnLeg() throws {
        let profile = RouteProfile(route: Fixture.outAndBackRoute)
        let total = try #require(profile.distances.last)
        let onTheWayBack = profile.coordinates[25]

        let match = try #require(profile.nearestPoint(to: onTheWayBack, near: profile.distances[24]))

        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[25], absoluteTolerance: 1))
        #expect(match.distanceAlongRoute > total / 2, "past the turn, so on the return leg")
    }

    /// Continuity must not become stickiness: a reference from the far side
    /// of the loop can't drag a match that's genuinely elsewhere.
    @Test("continuity only breaks ties, it doesn't override the geometry")
    func continuityDoesNotOverrideDistance() throws {
        let profile = RouteProfile(route: Fixture.loopRoute)
        let total = try #require(profile.distances.last)
        let quarterIndex = profile.coordinates.count / 4
        let quarterPoint = profile.coordinates[quarterIndex]

        let match = try #require(profile.nearestPoint(to: quarterPoint, near: total))
        #expect(
            match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[quarterIndex], absoluteTolerance: 1)
        )
        #expect(match.offRouteMeters < 1)
    }

    /// The returned offset has to describe the point actually returned —
    /// callers gate "am I on the trail?" on it, so reporting the raw-closest
    /// vertex's offset alongside a tie-broken position would let a fix be
    /// accepted on the strength of a point that wasn't chosen.
    @Test("the reported offset belongs to the point that was returned")
    func offsetDescribesReturnedPoint() throws {
        let profile = RouteProfile(route: Fixture.loopRoute)
        let total = try #require(profile.distances.last)
        let fix = CLLocationCoordinate2D(
            latitude: profile.coordinates[0].latitude + 0.00005,
            longitude: profile.coordinates[0].longitude
        )
        let match = try #require(profile.nearestPoint(to: fix, near: total))
        let resolved = try #require(profile.coordinate(atDistance: match.distanceAlongRoute))
        let trueOffset = CLLocation(latitude: fix.latitude, longitude: fix.longitude)
            .distance(from: CLLocation(latitude: resolved.latitude, longitude: resolved.longitude))
        #expect(match.offRouteMeters.isApproximatelyEqual(to: trueOffset, absoluteTolerance: 1))
    }

    // MARK: Progress (distance → fraction of the trail)

    @Test("progress runs from nothing at the start to all of it at the end")
    func progressSpansTheRoute() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let total = try #require(profile.distances.last)

        #expect(profile.totalDistanceMeters == total)
        #expect(profile.fractionComplete(atDistance: 0) == 0)
        #expect(profile.fractionComplete(atDistance: total) == 1)
        let half = try #require(profile.fractionComplete(atDistance: total / 2))
        #expect(half.isApproximatelyEqual(to: 0.5, absoluteTolerance: 1e-9))
        #expect(profile.remainingDistanceMeters(atDistance: 0) == total)
        #expect(profile.remainingDistanceMeters(atDistance: total) == 0)
    }

    /// The readout is fed by a live match, which can land a hair past the end
    /// of the route (or, projected onto the first segment, a hair before its
    /// start). Neither should ever print as 101% or −0%.
    @Test("progress clamps rather than overshooting the trail")
    func progressClamps() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let total = try #require(profile.distances.last)

        #expect(profile.fractionComplete(atDistance: -50) == 0)
        #expect(profile.fractionComplete(atDistance: total * 2) == 1)
        #expect(profile.remainingDistanceMeters(atDistance: total * 2) == 0)
    }

    /// A GPX whose points are all in one place has no length to be a fraction
    /// of — the caller shows the trail without a percentage rather than
    /// dividing by zero.
    @Test("a zero-length route has no progress to report")
    func progressNeedsLength() {
        let stationary = RouteCoordinate(latitude: 47.63, longitude: 12.86, elevation: 600)
        let profile = RouteProfile(route: [stationary, stationary])

        #expect(profile.totalDistanceMeters == 0)
        #expect(profile.fractionComplete(atDistance: 0) == nil)
        #expect(RouteProfile(route: []).fractionComplete(atDistance: 0) == nil)
    }

    /// The app's progress row and the widget's "62% · 1.4 mi left" are two
    /// readouts of one position, derived on two sides of an App Group. Given
    /// the same total they must not be able to disagree, so this hands one
    /// total to both and pins the arithmetic. The totals are not the same
    /// source, though: the widget divides by `Hike.distanceMeters`, which for
    /// a recording is the accumulator's figure rather than a haversine sum
    /// over the stored route.
    @Test("the app and the widget compute the same percentage")
    func progressMatchesTheWidget() throws {
        let profile = RouteProfile(route: Fixture.outAndBackRoute)
        let total = profile.totalDistanceMeters
        let snapshot = SharedTrailSnapshot(
            hikeID: UUID(),
            title: "Out and back",
            tintHex: "#FF0000",
            totalDistanceMeters: total,
            polyline: [],
            liveFix: .init(
                coordinate: .init(latitude: 47.63, longitude: 12.86),
                distanceAlongRouteMeters: total * 0.42,
                offRouteMeters: 3,
                timestamp: .now
            )
        )

        let app = try #require(profile.fractionComplete(atDistance: total * 0.42))
        let widget = try #require(snapshot.fractionComplete)
        #expect(app.isApproximatelyEqual(to: widget, absoluteTolerance: 1e-9))
        #expect(
            profile.remainingDistanceMeters(atDistance: total * 0.42).isApproximatelyEqual(
                to: snapshot.remainingDistanceMeters ?? 0,
                absoluteTolerance: 1e-9
            )
        )
    }

    // MARK: Degenerate routes

    /// A single-point "route" is degenerate but reachable (a GPX with one
    /// trackpoint); matching against it must answer rather than trap.
    @Test("a one-point route still answers")
    func singlePointRoute() throws {
        let profile = RouteProfile(route: [RouteCoordinate(latitude: 47.63, longitude: 12.86, elevation: 600)])
        let match = try #require(profile.nearestPoint(to: CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)))
        #expect(match.distanceAlongRoute == 0)
        #expect(match.offRouteMeters < 1)
        #expect(profile.coordinate(atDistance: 999) != nil)
    }

    @Test("zero-length segments do not poison matching or interpolation")
    func zeroLengthSegmentsRemainUsable() throws {
        let start = RouteCoordinate(
            latitude: 47.63,
            longitude: 12.86
        )
        let end = RouteCoordinate(
            latitude: 47.631,
            longitude: 12.86
        )
        let profile = RouteProfile(route: [start, start, end])
        let total = try #require(profile.distances.last)
        let midpoint = CLLocationCoordinate2D(
            latitude: 47.6305,
            longitude: 12.86
        )

        let match = try #require(
            profile.nearestPoint(to: midpoint, heading: 0)
        )
        let coordinate = try #require(
            profile.coordinate(atDistance: total / 2)
        )

        #expect(match.distanceAlongRoute.isFinite)
        #expect(match.offRouteMeters.isFinite)
        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: total / 2, absoluteTolerance: 1))
        #expect(coordinate.latitude.isApproximatelyEqual(to: midpoint.latitude, absoluteTolerance: 1e-6))
    }
}
