//
//  HikeDetailLineTests+Preparation.swift
//  OpenHikesTests
//
//  What the hosted hike screen shows, and matches a fix against, between a
//  new line landing and what is built from it: the build is held there.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import SwiftUI
import Synchronization
import Testing

extension HikeDetailLineTests {
    /// The screen's build of its line, which once armed holds the next result
    /// back until released, whether or not its run has been cancelled.
    nonisolated private final class HeldPreparation: Sendable {
        let gate = TestGate()
        private let isArmed = Mutex(false)

        func arm() {
            isArmed.withLock { $0 = true }
        }

        @concurrent
        func prepare(_ read: SelectedLine.Read) async throws(CancellationError) -> HikeDetailPreparedContent {
            let holds = isArmed.withLock { isArmed in
                defer { isArmed = false }
                return isArmed
            }
            guard holds else { return try await HikeDetailPreparation.prepare(reading: read) }
            // Of its own task, so that a cancelled run has a result to be late with.
            let built = await Task { try? await HikeDetailPreparation.prepare(reading: read) }.value
            await gate.wait()
            guard let built else { throw CancellationError() }
            return built
        }
    }

    /// The ridge with a clock and a pause halfway, so that the screen has
    /// figures and segments to show for it.
    private static let pausedRoute: [RouteCoordinate] = {
        let secondsPerPoint = 60.0
        let middle = Fixture.ridgeRoute.count / 2
        return Fixture.ridgeRoute.enumerated().map { index, point in
            RouteCoordinate(
                latitude: point.latitude,
                longitude: point.longitude,
                elevation: point.elevation,
                timestamp: Date(timeIntervalSinceReferenceDate: Double(index) * secondsPerPoint),
                boundary: index == middle ? .paused : nil
            )
        }
    }()

    /// How tall the card is: what a section that comes or goes changes.
    private static func cardHeight(in window: HostedWindow) throws -> CGFloat {
        window.render()
        func scrollViews(in view: UIView) -> [UIScrollView] {
            ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews(in:))
        }
        return try #require(scrollViews(in: window.window).map(\.contentSize.height).max())
    }

    /// A paused hike's screen with its line built, and the controller its
    /// graph's position is asked of.
    private func opened(
        preparing held: HeldPreparation,
        interaction: HikeDetailInteraction = HikeDetailInteraction(),
        configure: (Hike) -> Void
    ) async throws -> (hike: Hike, window: HostedWindow, capture: PhotoCaptureController) {
        let hike = Fixture.hike(in: container.mainContext, route: Self.pausedRoute, configure: configure)
        try await RemoteChangeLog.save(container.mainContext, settling: hike)
        await select(hike)
        let capture = PhotoCaptureController()
        let window = try host(
            hike,
            withHikesList: false,
            photoCapture: capture,
            preparing: held.prepare,
            interaction: interaction
        )
        await window.settle(until: "the screen has built its profile") { Self.trailhead(of: capture) != nil }
        window.render()
        return (hike, window, capture)
    }

    /// The start of the profile the screen holds, and `nil` while it holds
    /// none: where a place added now would stand.
    private static func trailhead(of capture: PhotoCaptureController) -> CLLocationCoordinate2D? {
        capture.subject?.placeAnchor?()
    }

    private func replaceLine(of hike: Hike, with route: [RouteCoordinate]) async throws {
        hike.replaceRoute(with: route)
        try await RemoteChangeLog.save(container.mainContext, settling: hike)
    }

    private static func moved(_ route: [RouteCoordinate], north degrees: Double) -> [RouteCoordinate] {
        route.map { point in
            var moved = point
            moved.latitude += degrees
            return moved
        }
    }

    @Test("while a newer line is built the graph goes, and the figures and the segments stay")
    func theFiguresStayWhileANewerLineIsBuilt() async throws {
        let held = HeldPreparation()
        defer { held.gate.release() }
        let (hike, window, capture) = try await opened(preparing: held) { hike in
            Self.followOff(hike)
            hike.tintHex = "#FF00FF"
        }
        defer { window.dismiss() }
        try #require(try Self.tintedPixels(of: window) > 0, "the premise: the graph is drawn")
        let height = try Self.cardHeight(in: window)

        held.arm()
        try await replaceLine(of: hike, with: Self.moved(Self.pausedRoute, north: 0.5))
        await window.settle(until: "the new line's build is held") { held.gate.isHolding }

        #expect(try Self.tintedPixels(of: window) == 0, "the old line's graph is gone")
        #expect(Self.trailhead(of: capture) == nil, "and so is its profile")
        #expect(try Self.cardHeight(in: window) == height, "the old line's figures and segments are still up")

        held.gate.release()
        await window.settle(until: "the new line's profile is there") {
            Self.isOnMovedRoute(Self.trailhead(of: capture))
        }
        #expect(try Self.tintedPixels(of: window) > 0, "the new line's graph")
        #expect(try Self.cardHeight(in: window) == height)
    }

    @Test("while a newer line is built no fix is matched against the old one")
    func noFixIsMatchedAgainstTheOldLine() async throws {
        let held = HeldPreparation()
        defer { held.gate.release() }
        let (hike, window, _) = try await opened(preparing: held, configure: Self.followOff)
        defer { window.dismiss() }
        try #require(model.walkSession.start(
            hike: hike,
            profile: RouteProfile(route: Self.pausedRoute),
            revision: TrailWalkRecord.routeRevision(of: Self.pausedRoute)
        ))

        held.arm()
        try await replaceLine(of: hike, with: Self.moved(Self.pausedRoute, north: 0.5))
        await window.settle(until: "the new line's build is held") { held.gate.isHolding }
        // Follow turned on matches the latest fix at once, here one on the old
        // line. The pin it clears first says that it has run.
        let onTheOldLine = CLLocation(
            coordinate: Self.pausedRoute[Self.pausedRoute.count / 3].clCoordinate,
            altitude: 0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            timestamp: .now
        )
        model.locationManager.locationManager(CLLocationManager(), didUpdateLocations: [onTheOldLine])
        highlight.move(to: CLLocationCoordinate2D(latitude: 10, longitude: 10))
        hike.autoFollowEnabled = true
        await window.settle(until: "Follow has taken the pin") { self.highlight.coordinate == nil }

        let record = try #require(model.walkSession.record, "the walk is still under way")
        #expect(record.lastFollowedDistanceMeters == nil, "nothing was matched against the line that is gone")
    }

    @Test("a result that comes late for an older line is not shown, and does not replace a newer one")
    func aLateResultIsDropped() async throws {
        let held = HeldPreparation()
        defer { held.gate.release() }
        let hike = Fixture.hike(in: container.mainContext, route: Self.pausedRoute, configure: Self.followOff)
        try await RemoteChangeLog.save(container.mainContext, settling: hike)
        await select(hike)
        let capture = PhotoCaptureController()
        held.arm()
        let window = try host(hike, withHikesList: false, photoCapture: capture, preparing: held.prepare)
        defer { window.dismiss() }
        await window.settle(until: "the first line's build is held") { held.gate.isHolding }

        try await replaceLine(of: hike, with: Self.moved(Self.pausedRoute, north: 0.5))
        await window.settle(until: "the newer line is on screen") { Self.isOnMovedRoute(self.highlight.coordinate) }

        // The late result, and then a third line's build, which is held only
        // once the late one has been taken or dropped.
        held.gate.release()
        held.arm()
        try await replaceLine(of: hike, with: Self.moved(Self.pausedRoute, north: 1))
        await window.settle(until: "the third line's build is held") { held.gate.isHolding }
        #expect(Self.isOnMovedRoute(highlight.coordinate), "the late result put no pin on the first line")
        #expect(Self.trailhead(of: capture) == nil, "and is not on screen")
    }

    @Test("a line that could not be read again leaves the screen as it is until a refresh reads it")
    func aFailedReadLeavesTheScreenAlone() async throws {
        let (hike, window, capture) = try await opened(preparing: HeldPreparation()) { hike in
            Self.followOff(hike)
            hike.tintHex = "#FF00FF"
        }
        defer { window.dismiss() }
        let height = try Self.cardHeight(in: window)

        lineFetches.fail(true)
        let moved = Self.moved(Self.pausedRoute, north: 0.5)
        try await SelectedLineStoreWatchTests.saveElsewhere(hike.id, in: container) { $0.replaceRoute(with: moved) }
        model.selectedLine.refresh()
        await model.selectedLine.refreshing?.value
        window.render()

        let trailhead = try #require(Self.trailhead(of: capture), "the profile is still there")
        #expect(!Self.isOnMovedRoute(trailhead))
        #expect(try Self.tintedPixels(of: window) > 0, "and the graph")
        #expect(try Self.cardHeight(in: window) == height, "and the figures")

        lineFetches.fail(false)
        model.selectedLine.refresh()
        await window.settle(until: "the refresh has read the new line") {
            Self.isOnMovedRoute(Self.trailhead(of: capture))
        }
    }

    /// The second window is the screen built again over the state it is kept
    /// by, as a turn of the phone builds it.
    @Test("an edit whose line could not be read leaves the screen on the line before it, and a turned one too")
    func aFailedReadAfterAnEditKeepsTheLine() async throws {
        let interaction = HikeDetailInteraction()
        let (hike, window, capture) = try await opened(
            preparing: HeldPreparation(),
            interaction: interaction
        ) { hike in
            Self.followOff(hike)
            hike.tintHex = "#FF00FF"
        }
        defer { window.dismiss() }

        lineFetches.fail(true)
        try await replaceLine(of: hike, with: Self.moved(Self.pausedRoute, north: 0.5))
        await window.settle(until: "the edited line's read has failed") {
            interaction.line.isOwed && self.model.selectedLine.refreshing == nil
        }
        window.render()
        let trailhead = try #require(Self.trailhead(of: capture), "the profile is still there")
        #expect(!Self.isOnMovedRoute(trailhead))
        #expect(try Self.tintedPixels(of: window) > 0, "and the graph")

        let turnedCapture = PhotoCaptureController()
        let turned = try host(hike, withHikesList: false, photoCapture: turnedCapture, interaction: interaction)
        defer { turned.dismiss() }
        await turned.settle(until: "the turned screen has built a profile") {
            Self.trailhead(of: turnedCapture) != nil
        }
        #expect(!Self.isOnMovedRoute(Self.trailhead(of: turnedCapture)))
        #expect(interaction.line.current?.route == Self.pausedRoute)

        lineFetches.fail(false)
        model.selectedLine.refresh()
        await turned.settle(until: "the edited line has been read") {
            Self.isOnMovedRoute(Self.trailhead(of: turnedCapture))
        }
        #expect(!interaction.line.isOwed)
    }

    /// About 44 m up the route, so that a step falls on its second point or well
    /// past it: just past, the match is held at the point
    /// (``RouteProfile/tieBreakToleranceMeters``).
    private static let stepDegrees = 0.0004
    private static let matchToleranceDegrees = 0.00005

    /// Fixes a step apart up the paused route's first leg, each matched before
    /// the next comes: five are more than a walk takes to begin.
    private func walk(_ steps: Range<Int>, in window: HostedWindow, _ capture: PhotoCaptureController) async {
        let trailhead = Self.pausedRoute[0]
        for step in steps {
            let latitude = trailhead.latitude + Double(step) * Self.stepDegrees
            let fix = CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: trailhead.longitude),
                altitude: 0,
                horizontalAccuracy: 5,
                verticalAccuracy: 5,
                timestamp: .now
            )
            model.locationManager.locationManager(CLLocationManager(), didUpdateLocations: [fix])
            await window.settle(until: "the fix is matched") {
                Self.trailhead(of: capture)?.latitude.isApproximatelyEqual(
                    to: latitude,
                    absoluteTolerance: Self.matchToleranceDegrees
                ) == true
            }
        }
    }

    @Test("following a line that could not be read again begins no walk along it, until a refresh reads it")
    func noWalkBeginsOnAnOwedLine() async throws {
        let interaction = HikeDetailInteraction()
        let (hike, window, capture) = try await opened(
            preparing: HeldPreparation(),
            interaction: interaction
        ) { $0.autoFollowEnabled = true }
        defer { window.dismiss() }
        lineFetches.fail(true)
        model.selectedLine.refresh()
        await window.settle(until: "the look has failed") {
            interaction.line.isOwed && self.model.selectedLine.refreshing == nil
        }

        await walk(0..<5, in: window, capture)
        #expect(model.walkSession.record == nil)

        lineFetches.fail(false)
        model.selectedLine.refresh()
        await window.settle(until: "the line has been read") { !interaction.line.isOwed }
        await walk(5..<10, in: window, capture)
        await window.settle(until: "the walk has begun") { self.model.walkSession.isWalking(hike.id) }
    }

    @Test("a first read that fails leaves the walk along the hike under way")
    func aFailedFirstReadEndsNoWalk() async throws {
        let hike = Fixture.hike(in: container.mainContext, route: Self.pausedRoute, configure: Self.followOff)
        try await RemoteChangeLog.save(container.mainContext, settling: hike)
        try #require(model.walkSession.start(
            hike: hike,
            profile: RouteProfile(route: Self.pausedRoute),
            revision: TrailWalkRecord.routeRevision(of: Self.pausedRoute)
        ))
        lineFetches.fail(true)
        await select(hike)
        highlight.move(to: CLLocationCoordinate2D(latitude: 10, longitude: 10))

        let window = try host(hike, withHikesList: false)
        defer { window.dismiss() }
        await window.settle(until: "the screen has taken the last hike's pin away") {
            self.highlight.coordinate == nil
        }
        #expect(model.walkSession.isWalking(hike.id))
    }
}
