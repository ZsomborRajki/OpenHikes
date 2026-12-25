//
//  RecordingEnduranceTests.swift
//  OpenHikesTests
//
//  A recording the length of a real hike, for what can only go wrong at that
//  scale: thousands of writes to the journal, ``SerialAsyncQueue`` with
//  thousands of operations behind one barrier, the accumulators after
//  thousands of additions, and ``RecordingTrace``'s decimation for the widget.
//
//  The walk itself, and the tolerances these tests hold the pipeline to, are
//  in `RecordingEnduranceWalk.swift`.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import Synchronization
import Testing

// MARK: - Tests

extension HikeRecorderTests {

    @Test("A six-hour recording comes back whole")
    func sixHourRecordingSurvivesTheJournalRoundTrip() async throws {
        let walk = EnduranceWalk()
        let hikeRecorder = makeRecorder()
        let journal = try #require(hikeRecorder.journal)
        await hikeRecorder.start()

        var delivered = 0
        for segment in enduranceSegments(of: walk.steps[...]) {
            deliver(segment)
            delivered += segment.count
            await hikeRecorder.journalQueue.drain()
            let flushed = try #require(await journal.loadSession())
            #expect(
                flushed.points.count == delivered,
                """
                the journal fell behind the recording after \
                \(delivered) fixes (seed \(walk.seed))
                """
            )
        }

        #expect(
            hikeRecorder.stats.pointCount == delivered,
            "a fix was dropped between delivery and the recorder (seed \(walk.seed))"
        )
        let liveDistance = hikeRecorder.stats.distanceMeters
        let liveElevationGain = hikeRecorder.stats.elevationGainMeters
        let widgetPolyline = hikeRecorder.trace.widgetPolyline().polyline

        let hike = try await hikeRecorder.stop()

        expectRouteIsWhole(hike.route, matches: walk, delivered: delivered)
        expectDistanceSurvived(hike, live: liveDistance, walk: walk)
        expectElevationSurvived(hike, live: liveElevationGain, seed: walk.seed)
        expectWidgetPolylineKeptTheShape(widgetPolyline, of: hike.route, seed: walk.seed)
    }

    /// Nothing is awaited while the fixes are delivered. Each write's operation
    /// ends on the main actor, so the whole hour piles up behind one barrier.
    @Test("Every fix accepted before the barrier is in the journal after it")
    func journalQueueDrainsAnHourOfFixesInOrder() async throws {
        let walk = EnduranceWalk(hours: 1)
        let hikeRecorder = makeRecorder()
        let journal = try #require(hikeRecorder.journal)
        await hikeRecorder.start()

        deliver(walk.steps[...])
        let accepted = hikeRecorder.stats.pointCount
        #expect(
            accepted == walk.steps.count,
            "a fix was rejected the generator meant to be accepted (seed \(walk.seed))"
        )

        await hikeRecorder.journalQueue.drain()

        let session = try #require(await journal.loadSession())
        #expect(
            session.points.count == accepted,
            """
            \(accepted - session.points.count) of \(accepted) fixes were \
            accepted but not durable once the queue drained (seed \(walk.seed))
            """
        )
        let outOfOrder = zip(session.points, session.points.dropFirst())
            .filter { $0.0.timestamp >= $0.1.timestamp }
        #expect(
            outOfOrder.isEmpty,
            "\(outOfOrder.count) journal records are out of order (seed \(walk.seed))"
        )
    }

    @Test("A stop widens the distance filter and walking again narrows it")
    func stationaryWindowWidensTheDistanceFilterMidRecording() async throws {
        // An hour, which the three stops still fit into, to stay cheap.
        let walk = EnduranceWalk(hours: 1)
        let hikeRecorder = makeRecorder()
        await hikeRecorder.start()
        #expect(source.currentProfile == .precise)

        let firstStop = try #require(walk.stopRanges.first)
        deliver(walk.steps[0..<firstStop.upperBound])
        #expect(
            source.currentProfile?.distanceFilter
                == RecordingEnergyPolicy.stationaryDistanceFilter,
            """
            standing still for six minutes did not widen the distance filter \
            (seed \(walk.seed))
            """
        )

        // Exactly the stretch between the first two stops, so that it cannot
        // end inside another stationary window.
        let secondStop = try #require(walk.stopRanges.dropFirst().first)
        deliver(
            walk.steps[firstStop.upperBound..<secondStop.lowerBound]
        )
        #expect(
            source.currentProfile == .precise,
            "walking again did not restore the precise profile (seed \(walk.seed))"
        )
    }

    /// The two conditions ``RecordingEnergyPolicy`` watches, arriving and
    /// clearing part-way through a recording.
    @Test("Low Power Mode and thermal pressure arriving mid-recording reach the GPS")
    func energyConditionsArrivingMidRecordingReachTheGPS() async {
        let power = Mutex(PowerState())
        let monitor = PowerStateMonitor(
            read: { power.withLock { $0 } },
            observesNotifications: false
        )
        let hikeRecorder = makeRecorder(powerMonitor: monitor)
        let walk = EnduranceWalk(hours: 1)
        await hikeRecorder.start()

        let thirds = enduranceSegments(of: walk.steps[...], count: 3)
        power.withLock { state in state = PowerState(isLowPowerModeEnabled: true) }
        monitor.refresh()
        deliver(thirds[0])
        await settleDelegateHop(until: "the conserving profile to be applied") {
            self.source.currentProfile?.desiredAccuracy
                == RecordingEnergyPolicy.conservingAccuracy
        }

        power.withLock { state in
            state = PowerState(isLowPowerModeEnabled: true, thermalState: .serious)
        }
        monitor.refresh()
        deliver(thirds[1])

        power.withLock { state in state = PowerState() }
        monitor.refresh()
        deliver(thirds[2])
        await settleDelegateHop(until: "the precise profile to be restored") {
            self.source.currentProfile?.desiredAccuracy == kCLLocationAccuracyBest
        }

        expectEnergyTransitions(source.appliedProfiles, seed: walk.seed)
    }
}

// MARK: - Driving the walk

extension HikeRecorderTests {

    private func enduranceSegments(
        of steps: ArraySlice<EnduranceStep>,
        count: Int = Endurance.segments
    ) -> [ArraySlice<EnduranceStep>] {
        guard count > 1 else { return [steps] }
        return (0..<count).map { index in
            let lower = steps.startIndex + steps.count * index / count
            let upper = steps.startIndex + steps.count * (index + 1) / count
            return steps[lower..<upper]
        }
    }

    /// Delivers without awaiting anything: the recorder has finished with each
    /// fix before the next one is built.
    private func deliver(_ steps: ArraySlice<EnduranceStep>) {
        for step in steps {
            clock.advance(by: step.interval)
            source.deliver(step.location(at: clock.now))
        }
    }
}

// MARK: - Assertions

extension HikeRecorderTests {

    /// The filter and the reason, never whole profiles: a stop may be in
    /// progress when a condition arrives, and it widens the filter without
    /// changing the reason.
    private func expectEnergyTransitions(
        _ profiles: [RecordingEnergyProfile],
        seed: UInt64
    ) {
        let reasons = profiles.map(\.reason)
        let autoPaused = RecordingEnergyPolicy.profile(for: .init(isAutoPaused: true)).reason
        let lowPower = RecordingEnergyPolicy.profile(for: .init(isLowPowerModeEnabled: true)).reason
        let hotLowPower = RecordingEnergyPolicy.profile(
            for: .init(isLowPowerModeEnabled: true, thermalState: .serious)
        ).reason
        #expect(
            profiles.contains { profile in
                profile.distanceFilter == RecordingEnergyPolicy.stationaryDistanceFilter
                    && profile.reason != autoPaused
            },
            "the stationary profile was never applied (seed \(seed)): \(profiles)"
        )
        #expect(
            reasons.contains(lowPower),
            "Low Power Mode never reached CoreLocation (seed \(seed)): \(reasons)"
        )
        #expect(hotLowPower != lowPower, "the next check would pass on Low Power Mode alone")
        #expect(
            reasons.contains(hotLowPower),
            """
            a hot phone in Low Power Mode never reached CoreLocation \
            (seed \(seed)): \(reasons)
            """
        )
        #expect(
            profiles.last?.desiredAccuracy == kCLLocationAccuracyBest,
            "the GPS stayed conservative after conditions cleared (seed \(seed))"
        )
    }

    private func expectRouteIsWhole(
        _ route: [RouteCoordinate],
        matches walk: EnduranceWalk,
        delivered: Int
    ) {
        #expect(
            route.count == delivered,
            """
            the saved route is \(route.count) points, \(delivered) were \
            accepted (seed \(walk.seed))
            """
        )
        let outOfOrder = zip(route, route.dropFirst()).filter { pair in
            guard let first = pair.0.timestamp, let second = pair.1.timestamp else { return true }
            return first >= second
        }
        #expect(
            outOfOrder.isEmpty,
            "\(outOfOrder.count) saved route points are out of order (seed \(walk.seed))"
        )
        #expect(
            route.first?.latitude == walk.steps.first?.latitude,
            "the route does not begin where the walk did (seed \(walk.seed))"
        )
        #expect(
            route.last?.longitude == walk.steps.last?.longitude,
            "the route does not end where the walk did (seed \(walk.seed))"
        )
    }

    private func expectDistanceSurvived(
        _ hike: Hike,
        live: Double,
        walk: EnduranceWalk
    ) {
        #expect(
            hike.distanceMeters.isApproximatelyEqual(
                to: live,
                absoluteTolerance: EnduranceExpectation.replayToleranceMeters
            ),
            """
            the journal replay produced \(hike.distanceMeters) m where the \
            live accumulator produced \(live) m (seed \(walk.seed))
            """
        )
        #expect(
            hike.distanceMeters
                <= walk.plannedDistanceMeters + EnduranceExpectation.overCountMeters,
            """
            \(hike.distanceMeters) m recorded for a \
            \(walk.plannedDistanceMeters) m walk — distance is being double \
            counted (seed \(walk.seed))
            """
        )
        #expect(
            hike.distanceMeters >= walk.plannedDistanceMeters
                * (1 - EnduranceExpectation.underCountFraction),
            """
            \(hike.distanceMeters) m recorded for a \
            \(walk.plannedDistanceMeters) m walk — more was lost than three \
            stationary windows can account for (seed \(walk.seed))
            """
        )
    }

    private func expectElevationSurvived(
        _ hike: Hike,
        live: Double?,
        seed: UInt64
    ) {
        let profile = RouteProfile(route: hike.route)
        guard let gain = profile.elevation.gainMeters else {
            Issue.record(
                "a route that climbs three times reported no elevation gain (seed \(seed))"
            )
            return
        }
        #expect(gain > 0, "the saved route reports no climb (seed \(seed))")
        guard let live else {
            Issue.record("the recorder reported no live elevation gain (seed \(seed))")
            return
        }
        #expect(
            gain.isApproximatelyEqual(to: live, absoluteTolerance: EnduranceExpectation.elevationToleranceMeters),
            """
            the saved profile reports \(gain) m of gain where the recorder \
            reported \(live) m (seed \(seed))
            """
        )
        let distance = profile.distances.last ?? 0
        #expect(
            distance >= hike.distanceMeters,
            """
            the route profile measures \(distance) m, less than the \
            \(hike.distanceMeters) m the hike stores — the accumulator can \
            only ever come in under a plain sum of the same legs (seed \(seed))
            """
        )
        #expect(
            distance - hike.distanceMeters
                <= hike.distanceMeters * EnduranceExpectation.profileExcessFraction,
            """
            the route profile measures \(distance) m where the hike stores \
            \(hike.distanceMeters) m — more than three stationary windows \
            can account for (seed \(seed))
            """
        )
    }

    private func expectWidgetPolylineKeptTheShape(
        _ polyline: [SharedTrailSnapshot.CodableCoordinate],
        of route: [RouteCoordinate],
        seed: UInt64
    ) {
        #expect(
            polyline.count <= EnduranceExpectation.widgetPolylineBudget,
            """
            the widget polyline grew to \(polyline.count) points over a \
            \(route.count) point route (seed \(seed))
            """
        )
        #expect(
            polyline.count > 2,
            "the widget polyline collapsed to \(polyline.count) points (seed \(seed))"
        )
        guard let first = polyline.first,
              let last = polyline.last,
              let routeFirst = route.first,
              let routeLast = route.last else {
            Issue.record("the widget polyline is empty (seed \(seed))")
            return
        }
        #expect(
            RouteGeometry.distanceMeters(
                from: CLLocationCoordinate2D(latitude: first.latitude, longitude: first.longitude),
                to: CLLocationCoordinate2D(latitude: routeFirst.latitude, longitude: routeFirst.longitude)
            ) < EnduranceExpectation.boundingBoxToleranceMeters,
            "the widget polyline does not start at the start of the walk (seed \(seed))"
        )
        #expect(
            RouteGeometry.distanceMeters(
                from: CLLocationCoordinate2D(latitude: last.latitude, longitude: last.longitude),
                to: CLLocationCoordinate2D(latitude: routeLast.latitude, longitude: routeLast.longitude)
            ) < EnduranceExpectation.boundingBoxToleranceMeters,
            "the widget polyline does not end at the end of the walk (seed \(seed))"
        )
        expectBoundingBoxSurvived(polyline, of: route, seed: seed)
    }

    private func expectBoundingBoxSurvived(
        _ polyline: [SharedTrailSnapshot.CodableCoordinate],
        of route: [RouteCoordinate],
        seed: UInt64
    ) {
        let latitudes = polyline.map(\.latitude)
        let longitudes = polyline.map(\.longitude)
        let routeLatitudes = route.map(\.latitude)
        let routeLongitudes = route.map(\.longitude)
        guard let low = latitudes.min(), let high = latitudes.max(),
              let west = longitudes.min(), let east = longitudes.max(),
              let routeLow = routeLatitudes.min(), let routeHigh = routeLatitudes.max(),
              let routeWest = routeLongitudes.min(), let routeEast = routeLongitudes.max() else {
            Issue.record("the widget polyline has no extent (seed \(seed))")
            return
        }
        let latitudeSpan = (high - low) * Endurance.metersPerDegreeLatitude
        let routeLatitudeSpan = (routeHigh - routeLow) * Endurance.metersPerDegreeLatitude
        let longitudeSpan = (east - west) * Endurance.metersPerDegreeLongitude
        let routeLongitudeSpan = (routeEast - routeWest) * Endurance.metersPerDegreeLongitude
        #expect(
            routeLatitudeSpan - latitudeSpan < EnduranceExpectation.boundingBoxToleranceMeters,
            """
            decimation lost \(routeLatitudeSpan - latitudeSpan) m of the \
            route's north-south extent (seed \(seed))
            """
        )
        #expect(
            routeLongitudeSpan - longitudeSpan < EnduranceExpectation.boundingBoxToleranceMeters,
            """
            decimation lost \(routeLongitudeSpan - longitudeSpan) m of the \
            route's east-west extent (seed \(seed))
            """
        )
    }
}
