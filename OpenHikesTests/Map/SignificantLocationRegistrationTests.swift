//
//  SignificantLocationRegistrationTests.swift
//  OpenHikesTests
//
//  What the app tells CoreLocation when unrelated features want the same
//  app-scoped registration, which is the thing no feature's own suite can
//  see: every stub in `BackgroundTrackingTests` and `LocationPublishingTests`
//  belongs to one consumer and answers only for it.
//

import CoreLocation
@testable import OpenHikes
import Testing

@Suite("Significant location registration")
struct SignificantLocationRegistrationTests {
    private let issuer = StubLocationMonitor()
    private let registration: SignificantLocationRegistration
    private let pausedRecording: SignificantLocationRegistration.Client
    private let trailMatching: SignificantLocationRegistration.Client
    private let trailMatchingMonitor = StubLocationMonitor()
    private let recordingMonitor = StubLocationMonitor()
    /// The recorder's own source, because which of its calls state a wish is
    /// the half a bare client would not show.
    private let recordingSource: SystemRecordingLocationSource

    init() {
        registration = SignificantLocationRegistration(monitor: issuer)
        pausedRecording = registration.client(for: .pausedRecording, monitor: recordingMonitor)
        trailMatching = registration.client(for: .trailMatching, monitor: trailMatchingMonitor)
        recordingMonitor.authorization = .always
        recordingSource = SystemRecordingLocationSource(movementWatch: pausedRecording)
    }

    /// The load-bearing one. A launch inherits whatever registration the
    /// previous process left — that is what lets significant-change monitoring
    /// relaunch an app, and why a force-quit does not clear it — so the first
    /// stand-down has to reach CoreLocation even though nothing in *this*
    /// process ever armed anything. A registration tracked as a plain `Bool`
    /// starting at `false` treats it as a no-op and leaves the leak standing.
    @Test("the first stand-down reaches CoreLocation though this process never armed")
    func firstStandDownIsIssued() {
        trailMatching.stopSignificantLocationUpdates()

        #expect(issuer.stopCount == 1)
        #expect(registration.armed.isEmpty)
    }

    @Test("the first arming reaches CoreLocation too")
    func firstArmIsIssued() {
        pausedRecording.startSignificantLocationUpdates()

        #expect(issuer.startCount == 1)
        #expect(registration.armed == [.pausedRecording])
    }

    /// `syncMonitoring` re-states its wish on every authorization change,
    /// every selection and every region crossing.
    @Test("re-stating a wish costs no further calls")
    func armingIsIdempotent() {
        pausedRecording.startSignificantLocationUpdates()
        pausedRecording.startSignificantLocationUpdates()
        pausedRecording.startSignificantLocationUpdates()

        #expect(issuer.startCount == 1)
    }

    @Test("a second reason arming does not register a second time")
    func secondReasonDoesNotRegisterAgain() {
        pausedRecording.startSignificantLocationUpdates()
        trailMatching.startSignificantLocationUpdates()

        #expect(issuer.startCount == 1)
        #expect(registration.armed == [.trailMatching, .pausedRecording])
    }

    /// The bug this type exists for: the tracker re-syncs — a selection, an
    /// authorization change, a region crossing — decides it has nothing to
    /// do, and calls stop on a registration a paused recording's watch is
    /// relying on.
    @Test("one reason standing down leaves the other's registration alone")
    func standingOneReasonDownKeepsTheOther() {
        pausedRecording.startSignificantLocationUpdates()
        trailMatching.startSignificantLocationUpdates()

        trailMatching.stopSignificantLocationUpdates()

        #expect(issuer.isMonitoring)
        #expect(issuer.stopCount == 0)
        #expect(registration.armed == [.pausedRecording])
    }

    /// And the other direction: the pause ends, and the tracker is still
    /// holding the same registration up.
    @Test("the registration comes down only when the last reason does")
    func lastReasonStandsTheRegistrationDown() {
        pausedRecording.startSignificantLocationUpdates()
        trailMatching.startSignificantLocationUpdates()

        pausedRecording.stopSignificantLocationUpdates()
        #expect(issuer.isMonitoring)

        trailMatching.stopSignificantLocationUpdates()
        #expect(!issuer.isMonitoring)
        #expect(issuer.stopCount == 1)
        #expect(registration.armed.isEmpty)
    }

    @Test("re-arming after the last reason stood down registers again")
    func armingAfterAFullStandDownRegistersAgain() {
        pausedRecording.startSignificantLocationUpdates()
        pausedRecording.stopSignificantLocationUpdates()

        pausedRecording.startSignificantLocationUpdates()

        #expect(issuer.startCount == 2)
        #expect(issuer.isMonitoring)
    }

    /// Starting, resuming, pausing and stopping a recording each end the
    /// pause's watch, whether or not there is one.
    @Test("a recording ending its watch leaves trail matching registered")
    func recordingStopKeepsTrailMatching() {
        trailMatching.startSignificantLocationUpdates()
        recordingSource.stopMovementWatch()
        #expect(registration.armed == [.trailMatching])

        recordingSource.startMovementWatch()
        #expect(registration.armed == [.trailMatching, .pausedRecording])

        recordingSource.stopRecordingUpdates()
        #expect(registration.armed == [.trailMatching])
        #expect(issuer.isMonitoring)
        #expect(issuer.startCount == 1)
        #expect(issuer.stopCount == 0)
    }

    @Test("a pause's watch ends with the pause when nothing else wants it")
    func pausedRecordingStandsDown() {
        recordingSource.startMovementWatch()
        #expect(issuer.isMonitoring)

        recordingSource.stopMovementWatch()

        #expect(!issuer.isMonitoring)
        #expect(registration.armed.isEmpty)
    }

    /// A watch left by a launch that died during a pause.
    @Test("a recorder that never watched still ends an inherited registration")
    func recordingClearsAnInheritedWatch() {
        recordingSource.stopMovementWatch()

        #expect(issuer.stopCount == 1)
    }

    /// Delivery is still per-manager: CoreLocation hands a significant change
    /// to every manager in the process that has a delegate, and each consumer
    /// needs its own. Only the decision is shared, so a client must put the
    /// delegate it is given on its own manager and not on the issuer's.
    @Test("each client's delegate goes on its own manager")
    func delegatesStayWithTheirOwnManager() {
        let recordingDelegate = StubMonitorDelegate()
        let trackerDelegate = StubMonitorDelegate()

        pausedRecording.monitorDelegate = recordingDelegate
        trailMatching.monitorDelegate = trackerDelegate

        #expect(recordingMonitor.monitorDelegateObject === recordingDelegate)
        #expect(trailMatchingMonitor.monitorDelegateObject === trackerDelegate)
        #expect(issuer.monitorDelegateObject == nil)
        #expect(pausedRecording.monitorDelegate === recordingDelegate)
    }

    /// Authorization is a question about the app, but it is answered by the
    /// consumer's own manager — the one whose delegate will carry the change —
    /// so that `authorizationChanged()` reads back from the same object that
    /// told it something had changed.
    @Test("a client answers authorization from its own manager")
    func authorizationComesFromTheClientsManager() {
        trailMatchingMonitor.authorization = .always
        recordingMonitor.authorization = .whenInUse

        #expect(trailMatching.isAlwaysAuthorized)
        #expect(!trailMatching.canRequestAlwaysAccess)
        #expect(!pausedRecording.isAlwaysAuthorized)
        #expect(pausedRecording.canRequestAlwaysAccess)

        trailMatching.requestAlwaysAccess()
        #expect(trailMatchingMonitor.alwaysAccessRequests == 1)
        #expect(recordingMonitor.alwaysAccessRequests == 0)
    }

    /// A stand-in for the delegate each consumer is: this suite is about where
    /// the reference lands, not about what is delivered to it.
    private final class StubMonitorDelegate: NSObject, CLLocationManagerDelegate {}
}
