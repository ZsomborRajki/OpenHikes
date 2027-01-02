//
//  MapCoordinatorTests+ActivityCapsule.swift
//  OpenHikesTests
//
//  What a finger on the map's activity capsule does to the map under it:
//  nothing, the gaps between its buttons included, for as long as the capsule is
//  up. See ``MapView/Coordinator/isOnControl(at:in:)``. And the opacity it comes
//  back at with the sheet part of the way over it.
//

import MapKit
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing
import UIKit

extension MapCoordinatorTests {
    /// A capsule standing for a walk under way, which offers what a recording
    /// does: a button that ends it, a pause and the status.
    struct CapsuleOverAWalk {
        let container: ModelContainer
        let walk: TrailWalkSession
        let capsule: MapActivityCapsule
        private let hike: Hike

        @MainActor
        init(clock: TestClock) throws {
            container = try Fixture.modelContainer()
            let context = container.mainContext
            walk = TrailWalkSession(context: context, clock: clock.read)
            let recorder = Fixture.recorder(in: container)
            capsule = MapActivityCapsule(
                recorder: recorder,
                walk: walk,
                recordingStop: RecordingStopQuestion(recorder: recorder, endings: EventFeed()),
                walkEnd: WalkEndQuestion(session: walk, endings: EventFeed()),
                openRequests: HikeOpenRequests()
            )
            hike = Fixture.hike(in: context, title: "Ridge Loop", route: Fixture.outAndBackRoute)
            try startWalking()
        }

        @MainActor
        func startWalking() throws {
            try #require(walk.start(hike: hike, profile: RouteProfile(route: hike.route)))
        }
    }

    @Test("the activity capsule speaks a walk's time in words")
    func walkTimeIsSpokenInWords() throws {
        let activity = try CapsuleOverAWalk(clock: clock)

        clock.advance(by: 3900)

        #expect(activity.capsule.statusFigures == HikeFormat.spokenDuration(3900))
    }

    private func makeMap(
        showing capsule: MapActivityCapsule,
        _ coordinator: MapView.Coordinator
    ) throws -> (map: MKMapView, host: MapActivityCapsuleControlsView) {
        var view = mapView()
        view.activityCapsule = capsule
        let map = makeMap(view, coordinator)
        let host = try #require(coordinator.activityCapsule.host)
        try #require(!host.isHidden, "precondition: the capsule is up")
        return (map, host)
    }

    /// The middle of each gap between two neighbouring buttons, on the map.
    private func gaps(in host: MapActivityCapsuleControlsView, on map: MKMapView) throws -> [CGPoint] {
        let frames = try [host.stopButton, host.pauseButton, host.statusButton].map { button in
            let piece = try #require(button)
            return piece.convert(piece.bounds, to: map)
        }
        return try zip(frames, frames.dropFirst()).map { left, right in
            try #require(left.maxX < right.minX, "precondition: there is a gap to tap")
            return CGPoint(x: (left.maxX + right.minX) / 2, y: left.midY)
        }
    }

    /// Dresses the capsule as `MapGlass` builds it below iOS 26: no effect on
    /// the container, and the thin material in each piece.
    private func dressAsEarlierGlass(_ host: MapActivityCapsuleControlsView) throws {
        let container = try #require(host.subviews.first as? UIVisualEffectView)
        let row = try #require(container.contentView.subviews.first as? UIStackView)
        container.effect = nil
        for piece in row.arrangedSubviews {
            try #require(piece as? UIVisualEffectView).effect = EarlierMapGlassView(shape: .capsule).effect
        }
    }

    @Test("a tap between the activity capsule's buttons opens nothing under it", arguments: [false, true])
    func tapBetweenTheCapsulesButtonsIsClaimed(onEarlierGlass: Bool) throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        let coordinator = MapView.Coordinator()
        let (map, host) = try makeMap(showing: activity.capsule, coordinator)
        defer { detach(map) }
        if onEarlierGlass {
            try dressAsEarlierGlass(host)
            map.layoutIfNeeded()
        }

        for gap in try gaps(in: host, on: map) {
            #expect(coordinator.isTapClaimed(at: gap, in: map))
        }
    }

    @Test("a finger between the activity capsule's buttons draws no line")
    func aStrokeDoesNotBeginBetweenTheCapsulesButtons() throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        let coordinator = MapView.Coordinator()
        let (map, host) = try makeMap(showing: activity.capsule, coordinator)
        defer { detach(map) }
        trailMaker.setEditing(true)
        trailMaker.tracing.isOn.toggle()
        let gaps = try gaps(in: host, on: map)
        let above = CGPoint(x: gaps[0].x, y: host.convert(host.bounds, to: map).minY - 1)
        #expect(coordinator.mayBeginTraceStroke(at: above, in: map), "precondition: a finger draws beside it")

        for gap in gaps {
            #expect(!coordinator.mayBeginTraceStroke(at: gap, in: map))
        }
    }

    @Test("a tap beside the activity capsule is the map's")
    func tapBesideTheCapsuleIsTheMaps() throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        let coordinator = MapView.Coordinator()
        let (map, host) = try makeMap(showing: activity.capsule, coordinator)
        defer { detach(map) }

        let frame = host.convert(host.bounds, to: map)
        for beside in [
            CGPoint(x: frame.minX - 1, y: frame.midY),
            CGPoint(x: frame.maxX + 1, y: frame.midY),
            CGPoint(x: frame.midX, y: frame.minY - 1),
        ] {
            #expect(!coordinator.isTapClaimed(at: beside, in: map))
        }
    }

    @Test("a capsule that has gone leaves the tap to the map")
    func aWithdrawnCapsuleClaimsNothing() async throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        let coordinator = MapView.Coordinator()
        let (map, host) = try makeMap(showing: activity.capsule, coordinator)
        defer { detach(map) }
        let gaps = try gaps(in: host, on: map)

        activity.walk.end()
        await settle(until: "the capsule is withdrawn") { host.isHidden }

        for gap in gaps {
            #expect(!coordinator.isTapClaimed(at: gap, in: map))
        }
    }

    @Test("a capsule that comes up mid-drag arrives at the sheet's opacity")
    func theCapsuleArrivesAtTheSheetsFade() async throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        let coordinator = MapView.Coordinator()
        let (map, host) = try makeMap(showing: activity.capsule, coordinator)
        defer { detach(map) }

        activity.walk.end()
        await settle(until: "the capsule is withdrawn") { host.isHidden }
        let covered = try dragSheetPartOver(map, coordinator)
        #expect(host.alpha == 0, "the drag does not bring back a capsule that has gone")

        try activity.startWalking()
        await settle(until: "the capsule to come back") { !host.isHidden }
        #expect(host.alpha == covered)
    }
}
