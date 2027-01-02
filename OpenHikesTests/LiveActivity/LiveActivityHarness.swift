//
//  LiveActivityHarness.swift
//  OpenHikesTests
//
//  What the Live Activity suites share: a controller over
//  `StubHikeActivityPresenter`, with a clock and waits that a test moves by hand,
//  and the two requests they are written against.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import UIKit

@MainActor
enum LiveActivityHarness {
    static let sessionID = UUID()
    static let hikeID = UUID()
    /// `nonisolated` for the `@Sendable` clock closures that read it.
    nonisolated static let start = Date(timeIntervalSince1970: fixedEpoch)

    nonisolated private static let fixedEpoch: TimeInterval = 1_750_000_000

    static let routeDistanceMeters: Double = 4000

    /// How long a running recording is left before it is sent again.
    static let refreshDelay = HikeLiveActivityController.recordingStaleAfter
        - HikeLiveActivityController.recordingRefreshLead

    /// A suite of its own: a write to `.standard` would change the host app for
    /// every suite after it.
    static func defaults(liveActivities: Bool = true) -> UserDefaults {
        let defaults = Scratch.defaults()
        defaults.set(liveActivities, forKey: SettingsSwitch.liveActivities.key)
        return defaults
    }

    struct Harness {
        let controller: HikeLiveActivityController
        let presenter: StubHikeActivityPresenter
        let now: Clock
        /// The controller's own suite, for turning the hiker's switch off.
        let defaults: UserDefaults
        /// The controller's own center. A post on `.default` would reach every
        /// other controller in the test host, which is a running app.
        let lifecycleCenter: NotificationCenter
        let waits: Waits

        /// Posts the untyped notification and not `DidBecomeActiveMessage`, because
        /// that is what UIKit posts: its bridge to the controller's typed observer
        /// is what has to keep working.
        func postDidBecomeActive() {
            lifecycleCenter.post(
                name: UIApplication.didBecomeActiveNotification,
                object: nil
            )
        }

        /// Moved by hand: a suite that waited out a twenty-second throttle would be
        /// measuring `Task.sleep`.
        final class Clock {
            var date: Date
            /// How far the wall clock has been set forward, which no time passed for.
            var correction: TimeInterval = 0
            private let origin = ContinuousClock.now
            private let start: Date

            var uptime: ContinuousClock.Instant {
                origin + .seconds(date.timeIntervalSince(start) - correction)
            }

            init(_ date: Date) {
                self.date = date
                start = date
            }
        }

        /// The waits the controller asked for, each held until ``endAll()``,
        /// which a test calls after moving ``Clock`` on. A cancelled wait throws
        /// at once, as `Task.sleep` does.
        final class Waits {
            private(set) var requested: [TimeInterval] = []
            private var pending: [UUID: (delay: TimeInterval, wait: CheckedContinuation<Void, Error>)] = [:]

            var isWaiting: Bool { !pending.isEmpty }
            /// The delays not yet ended or cancelled.
            var delays: [TimeInterval] { pending.values.map(\.delay).sorted() }

            func wait(_ delay: TimeInterval) async throws {
                requested.append(delay)
                let id = UUID()
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { pending[id] = (delay, $0) }
                } onCancel: {
                    Task { @MainActor in
                        self.pending.removeValue(forKey: id)?.wait.resume(throwing: CancellationError())
                    }
                }
            }

            func endAll() {
                let ended = pending.values
                pending.removeAll()
                for held in ended { held.wait.resume() }
            }
        }
    }

    static func harness(liveActivities: Bool = true) -> Harness {
        let presenter = StubHikeActivityPresenter()
        let clock = Harness.Clock(start)
        let suite = defaults(liveActivities: liveActivities)
        let center = NotificationCenter()
        let waits = Harness.Waits()
        let controller = HikeLiveActivityController(
            presenter: presenter,
            defaults: suite,
            clock: { MainActor.assumeIsolated { clock.date } },
            uptime: { MainActor.assumeIsolated { clock.uptime } },
            lifecycleCenter: center,
            sleep: { try await waits.wait($0) }
        )
        return Harness(
            controller: controller,
            presenter: presenter,
            now: clock,
            defaults: suite,
            lifecycleCenter: center,
            waits: waits
        )
    }

    static func recordingRequest(
        distanceMeters: Double = 1000,
        runState: HikeActivityAttributes.ContentState.RunState = .running,
        offRouteMeters: Double? = nil,
        elapsedSeconds: TimeInterval = 600,
        at date: Date = start,
        session: UUID = sessionID
    ) -> HikeActivityRequest {
        HikeActivityRequest(
            attributes: .recording(
                sessionID: session,
                title: "Morning walk",
                tintHex: "#34C759"
            ),
            state: .init(
                distanceMeters: distanceMeters,
                offRouteMeters: offRouteMeters,
                runState: runState,
                elapsedSeconds: elapsedSeconds,
                updatedAt: date
            )
        )
    }

    static func followingRequest(
        distanceMeters: Double = 500,
        offRouteMeters: Double? = 4,
        at date: Date = start
    ) -> HikeActivityRequest {
        HikeActivityRequest(
            attributes: HikeActivityAttributes(
                subject: .following(hikeID: hikeID),
                title: "Thumsee Loop",
                tintHex: "#34C759",
                routeDistanceMeters: routeDistanceMeters
            ),
            state: .init(
                distanceMeters: distanceMeters,
                offRouteMeters: offRouteMeters,
                updatedAt: date
            )
        )
    }
}
