//
//  PhotoTrailAnchorTests.swift
//  OpenHikesTests
//
//  The one rule in this feature a view can't be trusted to get right: when a
//  photo gets a place on the trail, and when it deliberately doesn't.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Photo trail anchor")
struct PhotoTrailAnchorTests {
    private static let liveMatchMeters: Double = 120
    private static let scrubbedMeters: Double = 340

    /// A match at ``liveMatchMeters`` on the ridge, standing where the route
    /// does there, as a projection onto an unbroken route does.
    private static func liveMatch(on profile: RouteProfile) throws -> PhotoTrailAnchor.LiveMatch {
        (liveMatchMeters, try #require(profile.coordinate(atDistance: liveMatchMeters)))
    }

    @Test("an untouched tracker at the start is not a position")
    func placeholderZeroIsNotAnAnchor() {
        // `HikeDetailView` parks the tracker at 0 when the profile is built,
        // before anything has been matched or dragged. Pinning to that would
        // put every photo at the trailhead.
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        #expect(PhotoTrailAnchor.coordinate(profile: profile, live: nil, scrubbed: 0) == nil)
    }

    @Test("a live match at the trailhead is a position")
    func liveZeroIsAnAnchor() throws {
        // The other side of the same coin: someone photographing the sign at
        // the start of the walk is at 0 for real.
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let trailhead = try #require(profile.coordinate(atDistance: 0))
        let photo = try #require(PhotoTrailAnchor.coordinate(profile: profile, live: (0, trailhead), scrubbed: 0))
        #expect(photo.latitude == trailhead.latitude)
        #expect(photo.longitude == trailhead.longitude)
    }

    @Test("a live match outranks a scrub")
    func liveWinsOverScrub() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let live = try Self.liveMatch(on: profile)
        let photo = try #require(
            PhotoTrailAnchor.coordinate(profile: profile, live: live, scrubbed: Self.scrubbedMeters)
        )
        #expect(photo.latitude == live.coordinate.latitude)
        #expect(photo.longitude == live.coordinate.longitude)
    }

    @Test("a nonsense distance anchors nothing")
    func nonFiniteDistancesAreRefused() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let point = try Self.liveMatch(on: profile).coordinate
        #expect(PhotoTrailAnchor.coordinate(profile: profile, live: (.nan, point), scrubbed: 0) == nil)
        #expect(PhotoTrailAnchor.coordinate(profile: profile, live: nil, scrubbed: .infinity) == nil)
        #expect(PhotoTrailAnchor.coordinate(profile: profile, live: (-1, point), scrubbed: 0) == nil)
    }

    @Test("no profile means no coordinate")
    func missingProfileYieldsNoCoordinate() throws {
        #expect(
            PhotoTrailAnchor.coordinate(
                profile: nil,
                live: try Self.liveMatch(on: RouteProfile(route: Fixture.ridgeRoute)),
                scrubbed: 0
            ) == nil
        )
    }

    /// No fix matches onto a route with no geometry, so what is left to ask
    /// about is a scrub.
    @Test("a route with no geometry yields no coordinate")
    func emptyRouteYieldsNoCoordinate() {
        let profile = RouteProfile(route: [])
        #expect(
            PhotoTrailAnchor.coordinate(
                profile: profile,
                live: nil,
                scrubbed: Self.scrubbedMeters
            ) == nil
        )
    }

    /// The ordinary live case, matched the way the hike's screen matches a
    /// fix: on a route with no pause, the point the projection fell on is the
    /// one its distance reads back as, so nothing moves for it.
    @Test("a live match is pinned where it fell")
    func liveMatchIsPinnedWhereItFell() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let onTheRidge = try #require(profile.coordinate(atDistance: Self.scrubbedMeters))
        let beside = CLLocationCoordinate2D(latitude: onTheRidge.latitude, longitude: onTheRidge.longitude + 0.0001)
        var anchor: FollowAnchor?
        let fix = RouteFix(coordinate: beside, horizontalAccuracy: 5, course: nil, timestamp: .now)
        let match = try #require(FollowAnchor.advance(&anchor, on: profile, to: fix, scope: .wholeRoute))
        let live: PhotoTrailAnchor.LiveMatch = (match.distanceAlongRoute, match.coordinate)

        let photo = try #require(PhotoTrailAnchor.coordinate(profile: profile, live: live, scrubbed: 0))
        let place = try #require(PhotoTrailAnchor.placeCoordinate(profile: profile, live: live, scrubbed: 0))
        let readBack = try #require(profile.coordinate(atDistance: match.distanceAlongRoute))

        #expect(RouteGeometry.distanceMeters(from: photo, to: match.coordinate) < 0.01)
        #expect(RouteGeometry.distanceMeters(from: place, to: match.coordinate) < 0.01)
        #expect(RouteGeometry.distanceMeters(from: photo, to: readBack) < 0.01)
    }

    /// Matches nothing can be pinned to: two with a distance no match has, and
    /// one whose point is no coordinate.
    private static var unusableMatches: [PhotoTrailAnchor.LiveMatch] {
        let stray = CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9)
        return [(.nan, stray), (-1, stray), (liveMatchMeters, CLLocationCoordinate2D(latitude: 91, longitude: 0))]
    }

    /// Such a match leaves the scrub in charge, read back from its own
    /// distance, rather than lending its point to it.
    @Test("an unusable live match leaves the scrub its own point")
    func refusedLiveMatchLeavesTheScrub() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let scrubbed = try #require(profile.coordinate(atDistance: Self.scrubbedMeters))

        for live in Self.unusableMatches {
            for pinned in [
                PhotoTrailAnchor.coordinate(profile: profile, live: live, scrubbed: Self.scrubbedMeters),
                PhotoTrailAnchor.placeCoordinate(profile: profile, live: live, scrubbed: Self.scrubbedMeters),
            ] {
                let point = try #require(pinned)
                #expect(point.latitude == scrubbed.latitude)
                #expect(point.longitude == scrubbed.longitude)
            }
        }
    }

    @Test("an unusable live match and an untouched tracker put a place at the trailhead, and a photo nowhere")
    func refusedLiveMatchLeavesTheTrailhead() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let trailhead = try #require(profile.coordinate(atDistance: 0))

        for live in Self.unusableMatches {
            #expect(PhotoTrailAnchor.coordinate(profile: profile, live: live, scrubbed: 0) == nil)
            let place = try #require(PhotoTrailAnchor.placeCoordinate(profile: profile, live: live, scrubbed: 0))
            #expect(place.latitude == trailhead.latitude)
            #expect(place.longitude == trailhead.longitude)
        }
    }

    @Test("a selected position resolves to a point on the route")
    func selectedPositionResolves() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let coordinate = try #require(
            PhotoTrailAnchor.coordinate(
                profile: profile,
                live: nil,
                scrubbed: Self.scrubbedMeters
            )
        )
        let expected = try #require(
            profile.coordinate(atDistance: Self.scrubbedMeters)
        )
        #expect(coordinate.latitude == expected.latitude)
        #expect(coordinate.longitude == expected.longitude)
    }

    @Test("a recording with no accepted fix has nowhere to pin")
    func recordingWithoutFixesHasNoAnchor() {
        #expect(PhotoTrailAnchor.recordingCoordinate(nil) == nil)
    }

    @Test("a recording pins to its last accepted fix")
    func recordingPinsToLastFix() throws {
        let last = try #require(Fixture.ridgeRoute.last)
        let coordinate = try #require(
            PhotoTrailAnchor.recordingCoordinate(
                RecordingPoint(
                    latitude: last.latitude,
                    longitude: last.longitude,
                    timestamp: .now,
                    horizontalAccuracy: 5
                )
            )
        )
        #expect(coordinate.latitude == last.latitude)
        #expect(coordinate.longitude == last.longitude)
    }

    @Test("an unusable recorded point is refused rather than pinned")
    func invalidRecordedPointIsRefused() {
        let broken = RecordingPoint(
            latitude: 91,
            longitude: 0,
            timestamp: .now,
            horizontalAccuracy: 5
        )
        #expect(PhotoTrailAnchor.recordingCoordinate(broken) == nil)
    }

    /// The regression the signature above exists to prevent. The draft `Hike`
    /// is inserted with `route: []` and only written when the recording stops,
    /// so a recording photo anchored from `currentHike.route` would never have
    /// been anchored at all — which is exactly what the first version did.
    @Test("a draft hike's route is empty while the walk is still going")
    func draftRouteIsEmptyDuringRecording() throws {
        let context = try Fixture.modelContext()
        let draft = Hike(
            title: "In progress",
            distanceMeters: 0,
            route: [],
            isRecording: true
        )
        context.insert(draft)

        #expect(draft.route.isEmpty)
    }

    // MARK: - Where a place added from the pill stands

    @Test("a place takes the photograph's position when there is one")
    func placeFollowsThePhotoRule() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let live = try Self.liveMatch(on: profile)
        let place = try #require(
            PhotoTrailAnchor.placeCoordinate(profile: profile, live: live, scrubbed: Self.scrubbedMeters)
        )
        let photo = try #require(
            PhotoTrailAnchor.coordinate(profile: profile, live: live, scrubbed: Self.scrubbedMeters)
        )
        // Auto-follow's live match outranks the scrub, for both.
        #expect(place.latitude == photo.latitude)
        #expect(place.longitude == photo.longitude)

        let scrubbed = try #require(
            PhotoTrailAnchor.placeCoordinate(profile: profile, live: nil, scrubbed: Self.scrubbedMeters)
        )
        let expected = try #require(profile.coordinate(atDistance: Self.scrubbedMeters))
        #expect(scrubbed.latitude == expected.latitude)
        #expect(scrubbed.longitude == expected.longitude)
    }

    @Test("an untouched tracker puts a place at the trailhead, where the graph shows it")
    func placeFallsBackToTheTrailhead() throws {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        // The case a photograph answers with no pin at all.
        #expect(PhotoTrailAnchor.coordinate(profile: profile, live: nil, scrubbed: 0) == nil)

        let place = try #require(PhotoTrailAnchor.placeCoordinate(profile: profile, live: nil, scrubbed: 0))
        let trailhead = try #require(profile.coordinate(atDistance: 0))
        #expect(place.latitude == trailhead.latitude)
        #expect(place.longitude == trailhead.longitude)
        #expect(PhotoTrailAnchor.placeCoordinate(profile: profile, live: nil, scrubbed: .nan) != nil)
    }

    @Test("no profile yet means nowhere to put a place")
    func placeNeedsAProfile() throws {
        let live = try Self.liveMatch(on: RouteProfile(route: Fixture.ridgeRoute))
        #expect(PhotoTrailAnchor.placeCoordinate(profile: nil, live: live, scrubbed: 0) == nil)
        #expect(PhotoTrailAnchor.placeCoordinate(profile: RouteProfile(route: []), live: nil, scrubbed: 0) == nil)
    }
}
