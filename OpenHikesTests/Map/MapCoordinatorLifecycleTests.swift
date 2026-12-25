//
//  MapCoordinatorLifecycleTests.swift
//  OpenHikesTests
//
//  `MapView.Coordinator` draws no fix of a recording while the app is in the
//  background, and catches up in one pass on return.
//
//  "Nothing was drawn" would also hold for a coordinator that had stopped
//  observing the trace. So a second one, made after the notification and still
//  in the foreground, draws every fix of the same trace.
//

#if os(iOS)
import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import Testing
import UIKit

/// Counts the overlay traffic sent to it: both maps end with the same
/// overlays, and only the count says what they cost.
final class OverlayCountingMapView: MKMapView {
    private(set) var addOverlayCount = 0
    private(set) var removeOverlayCount = 0

    override func addOverlay(_ overlay: MKOverlay, level: MKOverlayLevel) {
        addOverlayCount += 1
        super.addOverlay(overlay, level: level)
    }

    override func removeOverlay(_ overlay: MKOverlay) {
        removeOverlayCount += 1
        super.removeOverlay(overlay)
    }
}

@MainActor
final class LifecycleDeliverySentinel {
    private(set) var isDelivered = false

    func markDelivered() {
        isDelivered = true
    }
}

@MainActor
@Suite("Map coordinator app lifecycle")
struct MapCoordinatorLifecycleTests {
    /// Points about 1.1 m apart, past the 5 cm below which the trace takes a
    /// fix for noise.
    static func route(_ count: Int) -> [CLLocationCoordinate2D] {
        (0..<count).map { index in
            CLLocationCoordinate2D(
                latitude: 47.63 + Double(index) * 0.00001,
                longitude: 12.86
            )
        }
    }

    static func makeMap() -> OverlayCountingMapView {
        let map = OverlayCountingMapView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844)
        )
        map.layoutIfNeeded()
        return map
    }

    /// The coordinator that owns these overlays is about to deallocate.
    static func detach(_ map: MKMapView) {
        map.delegate = nil
        map.removeOverlays(map.overlays)
    }

    /// Posts an app-lifecycle notification and returns once the observers
    /// registered before this call have handled it.
    ///
    /// A test host cannot be backgrounded. This posts the legacy name that
    /// `UIApplication.DidEnterBackgroundMessage` and
    /// `WillEnterForegroundMessage` are built on, which reaches the
    /// coordinator because it registers no subject.
    ///
    /// The sentinel is registered after the observers under test and on the
    /// same terms, so it cannot run ahead of them, whether the center runs its
    /// blocks inline or schedules them.
    static func post(lifecycle name: Notification.Name) async {
        let sentinel = LifecycleDeliverySentinel()
        let token = NotificationCenter.default.addObserver(
            forName: name,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { sentinel.markDelivered() }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        NotificationCenter.default.post(name: name, object: nil)
        await settleDelegateHop(until: "\(name.rawValue) to reach the observers registered before it") {
            sentinel.isDelivered
        }
    }

    /// Every coordinator in this process hears these notifications, so one
    /// left in the background stays there for the rest of the bundle.
    static func restoreForeground() {
        NotificationCenter.default.post(
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }

    @Test("a backgrounded map draws no fix, then draws them all in one pass")
    func backgroundedFixesAreDeferredAndCaughtUpOnce() async throws {
        let seededPoints = 2
        let backgroundedFixes = 5
        let route = Self.route(seededPoints + backgroundedFixes + 1)
        let trace = RecordingTrace()
        for index in 0..<seededPoints {
            trace.append(route[index])
        }

        let backgrounded = MapView.Coordinator()
        let backgroundedMap = Self.makeMap()
        defer {
            Self.restoreForeground()
            Self.detach(backgroundedMap)
        }
        backgrounded.map = backgroundedMap
        backgrounded.observeRecordingTrace(trace, on: backgroundedMap)
        let seededOverlay = try #require(backgrounded.recordingTailOverlay)
        #expect(seededOverlay.pointCount == seededPoints)
        let addsBeforeLeaving = backgroundedMap.addOverlayCount
        let removesBeforeLeaving = backgroundedMap.removeOverlayCount
        let revisionBeforeLeaving = trace.revision

        await Self.post(lifecycle: UIApplication.didEnterBackgroundNotification)

        // Made after the notification, so it is still drawing.
        let stillForeground = MapView.Coordinator()
        let stillForegroundMap = Self.makeMap()
        defer { Self.detach(stillForegroundMap) }
        stillForeground.observeRecordingTrace(trace, on: stillForegroundMap)
        let twinAddsBeforeTheFixes = stillForegroundMap.addOverlayCount

        for index in seededPoints..<(seededPoints + backgroundedFixes) {
            trace.append(route[index])
            // Once the twin has drawn fix `index`, the backgrounded
            // coordinator has had the same chance to.
            await settleDelegateHop(until: "the foreground twin to draw fix \(index)") {
                stillForeground.recordingTailOverlay?.pointCount == index + 1
            }
        }

        let drawnWhileAway = try #require(backgrounded.recordingTailOverlay)
        #expect(drawnWhileAway === seededOverlay, "the line on the backgrounded map was never rebuilt")
        #expect(drawnWhileAway.pointCount == seededPoints)
        #expect(backgroundedMap.addOverlayCount == addsBeforeLeaving)
        #expect(backgroundedMap.removeOverlayCount == removesBeforeLeaving)
        #expect(
            trace.revision > revisionBeforeLeaving,
            "the trace has to have gone on accumulating, or nothing was deferred"
        )
        #expect(
            stillForegroundMap.addOverlayCount == twinAddsBeforeTheFixes + backgroundedFixes,
            "a polyline per fix is exactly what the backgrounded map did not pay for"
        )

        await Self.post(lifecycle: UIApplication.willEnterForegroundNotification)
        await settleDelegateHop(until: "the backgrounded map to catch up on its return") {
            backgrounded.recordingTailOverlay?.pointCount == seededPoints + backgroundedFixes
        }

        #expect(
            backgroundedMap.addOverlayCount == addsBeforeLeaving + 1,
            "five fixes have to cost one overlay on return, not five"
        )
        #expect(backgroundedMap.removeOverlayCount == removesBeforeLeaving + 1)

        // The catch-up would also pass for a coordinator that read the trace
        // once on its way back. Only one still observing draws a fix delivered
        // now.
        trace.append(route[route.count - 1])
        await settleDelegateHop(until: "a fix after the return to be drawn") {
            backgrounded.recordingTailOverlay?.pointCount == route.count
        }
        #expect(backgroundedMap.addOverlayCount == addsBeforeLeaving + 2)
    }

    /// The assertions are synchronous on purpose. The trace hands a fix on
    /// through a deferred re-entry, so a lifecycle handler that hopped first
    /// (`Task { @MainActor in … }`) would land behind a fix already in flight,
    /// and draw it after the app had gone away.
    ///
    /// Calling `observeRecordingTrace` directly stands in for that re-entry,
    /// which is what pins *when* the gate closed.
    @Test("the gate opens and closes at the post, not a turn later")
    func lifecycleGateMovesSynchronously() async throws {
        let seededPoints = 2
        let route = Self.route(seededPoints + 2)
        let trace = RecordingTrace()
        for index in 0..<seededPoints {
            trace.append(route[index])
        }

        let coordinator = MapView.Coordinator()
        let map = Self.makeMap()
        defer {
            Self.restoreForeground()
            Self.detach(map)
        }
        coordinator.map = map
        coordinator.observeRecordingTrace(trace, on: map)
        let seededOverlay = try #require(coordinator.recordingTailOverlay)
        let addsBeforeLeaving = map.addOverlayCount

        NotificationCenter.default.post(
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        trace.append(route[seededPoints])
        coordinator.observeRecordingTrace(trace, on: map)

        #expect(coordinator.recordingTailOverlay === seededOverlay, "the line was never rebuilt")
        #expect(seededOverlay.pointCount == seededPoints)
        #expect(map.addOverlayCount == addsBeforeLeaving)

        NotificationCenter.default.post(
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )

        #expect(
            coordinator.recordingTailOverlay?.pointCount == seededPoints + 1,
            "returning has to catch the deferred fix up in the post itself"
        )
        #expect(map.addOverlayCount == addsBeforeLeaving + 1)

        // The re-entry armed by the append above is still owed. One more fix
        // draws the whole trace, and the re-entry behind it must find nothing
        // left to draw. Overlays are counted because the points would not show
        // a redundant pass.
        trace.append(route[seededPoints + 1])
        await settleDelegateHop(until: "the queued re-entry to catch the last fix up") {
            coordinator.recordingTailOverlay?.pointCount == seededPoints + 2
        }
        #expect(map.addOverlayCount == addsBeforeLeaving + 2)
    }

    @Test("an absence long enough to seal a chunk still costs one pass")
    func aSealedChunkIsCaughtUpInOnePass() async throws {
        let seededPoints = 2
        let totalPoints = 300
        let route = Self.route(totalPoints)
        let trace = RecordingTrace()
        for index in 0..<seededPoints {
            trace.append(route[index])
        }

        let coordinator = MapView.Coordinator()
        let map = Self.makeMap()
        defer {
            Self.restoreForeground()
            Self.detach(map)
        }
        coordinator.map = map
        coordinator.observeRecordingTrace(trace, on: map)
        let addsBeforeLeaving = map.addOverlayCount

        await Self.post(lifecycle: UIApplication.didEnterBackgroundNotification)
        for index in seededPoints..<totalPoints {
            trace.append(route[index])
        }
        #expect(trace.committedChunks.count == 1, "the absence has to cross a seal to be the case described")

        await Self.post(lifecycle: UIApplication.willEnterForegroundNotification)
        await settleDelegateHop(until: "the sealed chunk and the tail to be installed") {
            coordinator.recordingChunkOverlays.count == 1
                && coordinator.recordingTailOverlay != nil
        }

        let chunk = try #require(coordinator.recordingChunkOverlays.first)
        #expect(chunk.pointCount == RecordingTrace.chunkSize)
        let tail = try #require(coordinator.recordingTailOverlay)
        #expect(tail.pointCount == trace.tail.count)
        #expect(
            map.addOverlayCount == addsBeforeLeaving + 2,
            "298 deferred fixes are worth one chunk and one tail, whatever else happened while away"
        )
    }

    /// The observation tells of a fix a turn late, so one that came just before the
    /// return has not been heard of yet.
    @Test("a fix that comes in the turn of the return is drawn by the return")
    func aFixInTheTurnOfTheReturnIsDrawnAtOnce() {
        let seededPoints = 2
        let route = Self.route(seededPoints + 1)
        let trace = RecordingTrace()
        route.prefix(seededPoints).forEach { trace.append($0) }
        let coordinator = MapView.Coordinator()
        let map = Self.makeMap()
        defer {
            Self.restoreForeground()
            Self.detach(map)
        }
        coordinator.map = map
        coordinator.observeRecordingTrace(trace, on: map)

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        trace.append(route[seededPoints])
        #expect(coordinator.recordingTailOverlay?.pointCount == seededPoints)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        #expect(coordinator.recordingTailOverlay?.pointCount == seededPoints + 1)
    }

    /// The catch-up runs on every return, not only on one that owes a fix.
    @Test("a return that finds nothing new draws nothing")
    func aReturnWithNothingNewDrawsNothing() throws {
        let trace = RecordingTrace()
        Self.route(3).forEach { trace.append($0) }
        let coordinator = MapView.Coordinator()
        let map = Self.makeMap()
        defer {
            Self.restoreForeground()
            Self.detach(map)
        }
        coordinator.map = map
        coordinator.observeRecordingTrace(trace, on: map)
        let drawn = try #require(coordinator.recordingTailOverlay)
        let addsBeforeLeaving = map.addOverlayCount

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        #expect(coordinator.recordingTailOverlay === drawn)
        #expect(map.addOverlayCount == addsBeforeLeaving)
        #expect(map.removeOverlayCount == 0)
    }

    /// The shading lives for the whole launch, so an observation holding its
    /// map would keep the map and its tiles. The map nothing observes shows
    /// that MapKit itself lets go here.
    @Test("a map taken down is released while the shading it observed lives on")
    func theShadingObservationLetsItsMapGo() async {
        let defaults = Scratch.defaults()
        let shading = RouteShading(provider: nil, defaults: defaults)
        let coordinator = MapView.Coordinator()
        weak var unobservedMap: MKMapView?
        weak var observedMap: MKMapView?
        autoreleasepool {
            let unobserved = Self.makeMap()
            let observed = Self.makeMap()
            coordinator.observeRouteShading(shading, on: observed)
            unobservedMap = unobserved
            observedMap = observed
            Self.detach(unobserved)
            Self.detach(observed)
        }

        await settleDelegateHop(until: "MapKit to let go of a map nothing observes") {
            unobservedMap == nil
        }
        await settleDelegateHop(until: "the map whose shading was observed to be released") {
            observedMap == nil
        }
        withExtendedLifetime((shading, coordinator)) { /* both outlive the map */ }
    }
}
#endif
