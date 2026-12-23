//
//  LocationFixStreamTests.swift
//  OpenHikesTests
//
//  What ``LocationManager/fixes`` owes its consumers: the fix that is already
//  current when iteration starts, one element for each accepted publish, and
//  nothing at all while the hiker stands still. More than one can iterate it
//  at once.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@Suite("Location fix stream")
struct LocationFixStreamTests {
    /// What one consumer of ``LocationManager/fixes`` received, in order.
    @MainActor
    private final class FixLog {
        private(set) var received: [CLLocationCoordinate2D?] = []
        var count: Int { received.count }
        var latitudes: [Double?] { received.map { $0?.latitude } }

        func append(_ coordinate: CLLocationCoordinate2D?) {
            received.append(coordinate)
        }
    }

    private let manager: LocationManager

    init() {
        manager = LocationManager()
    }

    /// Delivers a fix as CoreLocation does. `onMainActor` publishes it inline
    /// for a caller on the main actor, so `coordinate` has its answer when
    /// this returns. Only the consumer is still to be woken, which
    /// ``settle(_:untilCount:sourceLocation:)`` waits for.
    private func publish(latitude: Double, longitude: Double = 12.86) {
        manager.locationManager(
            CLLocationManager(),
            didUpdateLocations: [
                CLLocation(latitude: latitude, longitude: longitude)
            ]
        )
    }

    /// Waits until `log` holds at least `count` elements. Not exactly: one too
    /// many must not hang here, but fail the caller's assertion on the log's
    /// contents.
    @MainActor
    private func settle(
        _ log: FixLog,
        untilCount count: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await settleDelegateHop(
            until: Comment(rawValue: "the consumer to have received \(count) element(s)"),
            sourceLocation: sourceLocation
        ) {
            log.count >= count
        }
    }

    /// Starts a consumer. The caller cancels the task, so that the sequence
    /// does not outlive the test.
    @MainActor
    private func startConsumer(
        sourceLocation: SourceLocation = #_sourceLocation
    ) async -> (log: FixLog, task: Task<Void, Never>) {
        let log = FixLog()
        let task = Task { @MainActor in
            for await coordinate in manager.fixes {
                log.append(coordinate)
            }
        }
        // The sequence opens with the value it starts tracking.
        await settle(log, untilCount: 1, sourceLocation: sourceLocation)
        return (log, task)
    }

    /// Waiting for the *next* fix would leave the chart without its live
    /// marker for as long as the hiker stays put.
    @Test("iterating starts from the fix that is already current")
    func currentFixArrivesFirst() async {
        publish(latitude: 47.63)
        #expect(manager.coordinate?.latitude == 47.63, "precondition: the fix was published")

        let consumer = await startConsumer()
        defer { consumer.task.cancel() }

        #expect(consumer.log.latitudes == [47.63])
    }

    @Test("a consumer that starts before the first fix is woken by it")
    func firstFixWakesAWaitingConsumer() async {
        let consumer = await startConsumer()
        defer { consumer.task.cancel() }
        #expect(consumer.log.latitudes == [nil], "no fix yet, and the sequence says so")

        publish(latitude: 47.63)
        await settle(consumer.log, untilCount: 2)

        #expect(consumer.log.latitudes == [nil, 47.63])
    }

    /// Core Location sends a fresh first fix every time the feed resumes,
    /// often for the same place, and `LocationManager.publish` drops it.
    @Test("standing still wakes nobody")
    func repeatedFixesDoNotWake() async {
        publish(latitude: 47.63)
        let consumer = await startConsumer()
        defer { consumer.task.cancel() }
        #expect(consumer.log.count == 1)

        publish(latitude: 47.63)
        publish(latitude: 47.63)
        // An element that never arrives is no condition to wait for. So wait
        // for one that must: a fix that really moved is the consumer's
        // *second* element only if the two repeats woke nobody.
        publish(latitude: 47.64)
        await settle(consumer.log, untilCount: 2)

        #expect(
            consumer.log.latitudes == [47.63, 47.64],
            "three fixes at one spot, and not one element between them"
        )
    }

    @Test("moving on wakes the consumer again")
    func movementWakesConsumer() async {
        publish(latitude: 47.63)
        let consumer = await startConsumer()
        defer { consumer.task.cancel() }

        publish(latitude: 47.64)
        await settle(consumer.log, untilCount: 2)

        #expect(consumer.log.latitudes == [47.63, 47.64])
    }

    /// An `AsyncStream` from one stored continuation would give the fix to
    /// whichever consumer asked first.
    @Test("every consumer sees every fix")
    func fanOutReachesEveryConsumer() async {
        publish(latitude: 47.63)
        let first = await startConsumer()
        let second = await startConsumer()
        defer {
            first.task.cancel()
            second.task.cancel()
        }

        publish(latitude: 47.64)
        await settle(first.log, untilCount: 2)
        await settle(second.log, untilCount: 2)

        #expect(first.log.latitudes == [47.63, 47.64])
        #expect(second.log.latitudes == [47.63, 47.64])
    }

    @Test("a rejected fix is not published to consumers")
    func rejectedFixesAreNotDelivered() async {
        let consumer = await startConsumer()
        defer { consumer.task.cancel() }

        manager.locationManager(
            CLLocationManager(),
            didUpdateLocations: [
                CLLocation(
                    coordinate: CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86),
                    altitude: 0,
                    horizontalAccuracy: 5,
                    verticalAccuracy: 5,
                    timestamp: Date(timeIntervalSinceNow: -600)
                ),
            ]
        )
        // The same barrier as in `repeatedFixesDoNotWake`: wait for a fix that
        // is accepted, and check that the rejected one did not get in ahead of
        // it.
        publish(latitude: 47.64)
        await settle(consumer.log, untilCount: 2)

        #expect(
            consumer.log.latitudes == [nil, 47.64],
            "too old to publish, so nothing to wake on"
        )
    }
}
