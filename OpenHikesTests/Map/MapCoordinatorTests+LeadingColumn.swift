//
//  MapCoordinatorTests+LeadingColumn.swift
//  OpenHikesTests
//
//  The controls over the credit line, on the map's leading edge: each stands on
//  the next one down that is up. Where the camera pill alone stands is in
//  `MapCoordinatorTests+Attribution.swift`.
//

#if os(iOS)
import Foundation
import MapKit
@testable import OpenHikes
import RealModule
import SwiftData
import Testing
import UIKit

extension MapCoordinatorTests {
    /// Junction warnings that take no fix and say nothing.
    func junctionGuide(for walk: TrailWalkSession) -> JunctionGuide {
        JunctionGuide(
            walk: walk,
            graph: nil,
            defaults: Scratch.defaults(),
            feed: HeldJunctionFeed(),
            voice: HeardJunctionVoice()
        )
    }

    /// Checks that `views` are the controls that are up, each a gap over the one
    /// before it, and the first over the credit line, or in its place.
    func expectColumn(
        _ views: [UIView],
        on map: MKMapView,
        _ coordinator: MapView.Coordinator,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let credit = try #require(coordinator.attributionView)
        let tracking = try #require(coordinator.trackingButton)
        layOut(map)
        let up = coordinator.leadingColumn.joined().compactMap { $0.isUp ? $0.view : nil }
        #expect(up == views, sourceLocation: sourceLocation)
        var foot = credit.isHidden ? tracking.frame.maxY : credit.frame.minY - MapView.creditLineSpacing
        for frame in views.map(\.frame) {
            #expect(frame.minX == MapView.controlInset, sourceLocation: sourceLocation)
            #expect(frame.maxY.isApproximatelyEqual(to: foot, absoluteTolerance: 1), sourceLocation: sourceLocation)
            foot = frame.minY - MapView.creditLineSpacing
        }
    }

    @Test("each control of the leading column stands on the next one down that is up", arguments: [true, false])
    func controlsStandOnEachOther(isCredited: Bool) async throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        activity.walk.end()
        var view = mapView(base: isCredited ? .tiles(Self.osm) : .system(.standard))
        view.activityCapsule = activity.capsule
        view.junctionGuide = junctionGuide(for: activity.walk)
        let coordinator = MapView.Coordinator()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        let capsule = try #require(coordinator.activityCapsule.host)
        let junction = try #require(coordinator.junctionButton.glass)
        let camera = try #require(coordinator.photoControls)
        let maker = try #require(coordinator.trailDraftControls)
        let draw = try #require(coordinator.traceMap.glass)
        let hike = Fixture.hike(in: activity.container.mainContext)

        // Checks the column once `pill` alone of the three is up.
        func expectPill(_ pill: UIView?, sourceLocation: SourceLocation = #_sourceLocation) async throws {
            await settle(until: "the pills to take turns", sourceLocation: sourceLocation) {
                [camera, maker, draw].allSatisfy { $0.isUserInteractionEnabled == ($0 === pill) }
            }
            let views = [capsule, pill, junction].compactMap(\.self)
            try expectColumn(views, on: map, coordinator, sourceLocation: sourceLocation)
        }

        try activity.startWalking()
        await settle(until: "the walk's controls to come up") { !capsule.isHidden && !junction.isHidden }
        try await expectPill(nil)

        let photographed = photoCapture.attach(to: hike) { _ in nil }
        try await expectPill(camera)
        photoCapture.detach(token: photographed)
        try await expectPill(nil)
        trailMaker.setHostScreenPresent(false)
        try await expectPill(maker)
        trailMaker.setHostScreenPresent(true)
        try await expectPill(nil)
        trailMaker.setEditing(true)
        try await expectPill(draw)
        trailMaker.setEditing(false)
        try await expectPill(nil)
    }

    @Test("a pill steps back down as the capsule goes, and up onto it as it comes")
    func aPillStepsOntoTheCapsule() async throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        trailMaker.setHostScreenPresent(false)
        var view = mapView()
        view.activityCapsule = activity.capsule
        let coordinator = MapView.Coordinator()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        let capsule = try #require(coordinator.activityCapsule.host)
        let maker = try #require(coordinator.trailDraftControls)
        try expectColumn([capsule, maker], on: map, coordinator)

        activity.walk.end()
        await settle(until: "the capsule to go") { !capsule.isUserInteractionEnabled }
        try expectColumn([maker], on: map, coordinator)

        try activity.startWalking()
        await settle(until: "the capsule to come up") { capsule.isUserInteractionEnabled }
        try expectColumn([capsule, maker], on: map, coordinator)
    }

    /// A control with no place yet would come up in the map's corner, and slide
    /// out of it under the capsule's animation.
    @Test("a control that has not been up yet has its place already", arguments: [true, false])
    func controlsWaitInTheirPlaces(isCredited: Bool) throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        activity.walk.end()
        var view = mapView(base: isCredited ? .tiles(Self.osm) : .system(.standard))
        view.activityCapsule = activity.capsule
        let coordinator = MapView.Coordinator()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        try expectColumn([], on: map, coordinator)

        let credit = try #require(coordinator.attributionView)
        let tracking = try #require(coordinator.trackingButton)
        let foot = isCredited ? credit.frame.minY - MapView.creditLineSpacing : tracking.frame.maxY
        for control in coordinator.leadingColumn.joined() {
            let frame = try #require(control.view).frame
            #expect(frame.minX == MapView.controlInset)
            #expect(frame.maxY.isApproximatelyEqual(to: foot, absoluteTolerance: 1))
        }
    }

    @Test("a control on its way out fades where it stood, and comes up again in its place")
    func aLeavingControlStays() async throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        activity.walk.end()
        var view = mapView(base: .system(.standard))
        view.junctionGuide = junctionGuide(for: activity.walk)
        let coordinator = MapView.Coordinator()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        let camera = try #require(coordinator.photoControls)
        let junction = try #require(coordinator.junctionButton.glass)
        let stood = junction.frame

        // Neither up nor hidden, as a fade leaves it until it lands. By hand,
        // because a view in no window is not animated.
        junction.isHidden = false
        photoCapture.attach(to: Fixture.hike(in: activity.container.mainContext)) { _ in nil }
        await settle(until: "the camera pill to come up") { !camera.isHidden }
        try expectColumn([camera], on: map, coordinator)
        #expect(junction.frame == stood)

        junction.isHidden = true
        try activity.startWalking()
        await settle(until: "the junction button to come up") { !junction.isHidden }
        try expectColumn([camera, junction], on: map, coordinator)
    }

    @Test("ending the walk moves the maker down without carrying the fading junction button with it")
    func junctionStaysAsThePillStepsDown() throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        trailMaker.setHostScreenPresent(false)
        var view = mapView()
        view.activityCapsule = activity.capsule
        view.junctionGuide = junctionGuide(for: activity.walk)
        let coordinator = MapView.Coordinator()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        let capsule = try #require(coordinator.activityCapsule.host)
        let maker = try #require(coordinator.trailDraftControls)
        let junction = try #require(coordinator.junctionButton.glass)
        try expectColumn([capsule, maker, junction], on: map, coordinator)
        let before = junction.frame
        let pillBottom = maker.frame.maxY

        activity.walk.end()
        // Run the capsule's layout first, before either fade has hidden its view.
        coordinator.activityCapsule.isUp = false
        coordinator.applyLeadingColumn()

        try expectColumn([maker], on: map, coordinator)
        #expect(maker.frame.maxY > pillBottom)
        #expect(!junction.isHidden)
        #expect(junction.frame == before)
    }

    /// A constraint write lays the map out, and each of these asks.
    @Test("a change of map that leaves the column as it was writes no constraint", arguments: [true, false])
    func anUnchangedColumnIsLeftAlone(isCredited: Bool) throws {
        let activity = try CapsuleOverAWalk(clock: clock)
        photoCapture.attach(to: Fixture.hike(in: activity.container.mainContext)) { _ in nil }
        var view = mapView(base: isCredited ? .tiles(Self.osm) : .system(.standard))
        view.activityCapsule = activity.capsule
        view.junctionGuide = junctionGuide(for: activity.walk)
        let coordinator = MapView.Coordinator()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        let before = map.constraints

        mapView(base: isCredited ? .tiles(Self.other) : .system(.hybrid)).update(map, coordinator)

        #expect(map.constraints.count == before.count)
        #expect(zip(map.constraints, before).allSatisfy { $0 === $1 })
    }
}
#endif
