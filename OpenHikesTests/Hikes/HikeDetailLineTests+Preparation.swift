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
import SwiftData
import SwiftUI
import Synchronization
import Testing

extension HikeDetailLineTests {
    /// The screen's build of its line, which once armed holds the next result
    /// back until opened, whether or not its run has been cancelled.
    nonisolated private final class HeldPreparation: Sendable {
        private struct State {
            var isArmed = false
            var isOpen = false
            var waiting: CheckedContinuation<Void, Never>?
        }

        private let state = Mutex(State())

        /// Whether the held build is done and waiting.
        var isHolding: Bool { state.withLock { $0.waiting != nil } }

        func arm() {
            state.withLock { $0.isArmed = true }
        }

        @concurrent
        func prepare(_ read: SelectedLine.Read) async throws(CancellationError) -> HikeDetailPreparedContent {
            let holds = state.withLock { state in
                defer { state.isArmed = false }
                return state.isArmed
            }
            guard holds else { return try await HikeDetailPreparation.prepare(reading: read) }
            // Of its own task, so that a cancelled run has a result to be late with.
            let built = await Task { try? await HikeDetailPreparation.prepare(reading: read) }.value
            await withCheckedContinuation { continuation in
                let isOpen = state.withLock { state in
                    if !state.isOpen { state.waiting = continuation }
                    return state.isOpen
                }
                if isOpen { continuation.resume() }
            }
            guard let built else { throw CancellationError() }
            return built
        }

        /// Lets the held result go. Safe to call again.
        func open() {
            let waiting = state.withLock { state in
                defer { state.waiting = nil }
                return state.waiting
            }
            waiting?.resume()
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
    private static func cardHeight(in window: UIWindow) throws -> CGFloat {
        window.layoutIfNeeded()
        func scrollViews(in view: UIView) -> [UIScrollView] {
            ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews(in:))
        }
        return try #require(scrollViews(in: window).map(\.contentSize.height).max())
    }

    /// A paused hike's screen with its line built, and the controller its
    /// graph's position is asked of.
    private func opened(
        preparing held: HeldPreparation,
        configure: (Hike) -> Void
    ) async throws -> (hike: Hike, window: UIWindow, capture: PhotoCaptureController) {
        let hike = Fixture.hike(in: container.mainContext, route: Self.pausedRoute, configure: configure)
        try await RemoteChangeLog.save(container.mainContext, settling: hike)
        await select(hike)
        let capture = PhotoCaptureController()
        let window = try host(hike, withHikesList: false, photoCapture: capture, preparing: held.prepare)
        await settleDelegateHop(until: "the screen has built its profile") { Self.trailhead(of: capture) != nil }
        window.layoutIfNeeded()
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
        defer { held.open() }
        let (hike, window, capture) = try await opened(preparing: held) { hike in
            Self.followOff(hike)
            hike.tintHex = "#FF00FF"
        }
        defer { Self.takeDown(window) }
        try #require(try Self.tintedPixels(of: window) > 0, "the premise: the graph is drawn")
        let height = try Self.cardHeight(in: window)

        held.arm()
        try await replaceLine(of: hike, with: Self.moved(Self.pausedRoute, north: 0.5))
        await settleDelegateHop(until: "the new line's build is held") { held.isHolding }

        #expect(try Self.tintedPixels(of: window) == 0, "the old line's graph is gone")
        #expect(Self.trailhead(of: capture) == nil, "and so is its profile")
        #expect(try Self.cardHeight(in: window) == height, "the old line's figures and segments are still up")

        held.open()
        await settleDelegateHop(until: "the new line's profile is there") {
            Self.isOnMovedRoute(Self.trailhead(of: capture))
        }
        #expect(try Self.tintedPixels(of: window) > 0, "the new line's graph")
        #expect(try Self.cardHeight(in: window) == height)
    }

    @Test("while a newer line is built no fix is matched against the old one")
    func noFixIsMatchedAgainstTheOldLine() async throws {
        let held = HeldPreparation()
        defer { held.open() }
        let (hike, window, _) = try await opened(preparing: held, configure: Self.followOff)
        defer { Self.takeDown(window) }
        try #require(model.walkSession.start(
            hike: hike,
            profile: RouteProfile(route: Self.pausedRoute),
            revision: TrailWalkRecord.routeRevision(of: Self.pausedRoute)
        ))

        held.arm()
        try await replaceLine(of: hike, with: Self.moved(Self.pausedRoute, north: 0.5))
        await settleDelegateHop(until: "the new line's build is held") { held.isHolding }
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
        window.layoutIfNeeded()
        await settleDelegateHop(until: "Follow has taken the pin") { self.highlight.coordinate == nil }

        let record = try #require(model.walkSession.record, "the walk is still under way")
        #expect(record.lastFollowedDistanceMeters == nil, "nothing was matched against the line that is gone")
    }

    @Test("a result that comes late for an older line is not shown, and does not replace a newer one")
    func aLateResultIsDropped() async throws {
        let held = HeldPreparation()
        defer { held.open() }
        let hike = Fixture.hike(in: container.mainContext, route: Self.pausedRoute, configure: Self.followOff)
        try await RemoteChangeLog.save(container.mainContext, settling: hike)
        await select(hike)
        let capture = PhotoCaptureController()
        held.arm()
        let window = try host(hike, withHikesList: false, photoCapture: capture, preparing: held.prepare)
        defer { Self.takeDown(window) }
        await settleDelegateHop(until: "the first line's build is held") { held.isHolding }

        try await replaceLine(of: hike, with: Self.moved(Self.pausedRoute, north: 0.5))
        await settleDelegateHop(until: "the newer line is on screen") { Self.isOnMovedRoute(self.highlight.coordinate) }

        // The late result, and then a third line's build, which is held only
        // once the late one has been taken or dropped.
        held.open()
        held.arm()
        try await replaceLine(of: hike, with: Self.moved(Self.pausedRoute, north: 1))
        await settleDelegateHop(until: "the third line's build is held") { held.isHolding }
        #expect(Self.isOnMovedRoute(highlight.coordinate), "the late result put no pin on the first line")
        #expect(Self.trailhead(of: capture) == nil, "and is not on screen")
    }

    @Test("a line that could not be read again leaves the screen as it is until a refresh reads it")
    func aFailedReadLeavesTheScreenAlone() async throws {
        let (hike, window, capture) = try await opened(preparing: HeldPreparation()) { hike in
            Self.followOff(hike)
            hike.tintHex = "#FF00FF"
        }
        defer { Self.takeDown(window) }
        let height = try Self.cardHeight(in: window)

        lineFetches.fail(true)
        let moved = Self.moved(Self.pausedRoute, north: 0.5)
        try await SelectedLineStoreWatchTests.saveElsewhere(hike.id, in: container) { $0.replaceRoute(with: moved) }
        model.selectedLine.refresh()
        await model.selectedLine.refreshing?.value
        window.layoutIfNeeded()

        let trailhead = try #require(Self.trailhead(of: capture), "the profile is still there")
        #expect(!Self.isOnMovedRoute(trailhead))
        #expect(try Self.tintedPixels(of: window) > 0, "and the graph")
        #expect(try Self.cardHeight(in: window) == height, "and the figures")

        lineFetches.fail(false)
        model.selectedLine.refresh()
        await settleDelegateHop(until: "the refresh has read the new line") {
            Self.isOnMovedRoute(Self.trailhead(of: capture))
        }
    }
}
