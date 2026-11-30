//
//  CloudSyncEventMatchingTests.swift
//  OpenHikesTests
//
//  Whether the iCloud row matches each mirroring event's end to its own
//  beginning.
//
//  The reducer used to hear an outcome with no event attached, and kept one
//  flag for "under way" and one slot for a failure across all of them. So an
//  export that ended while an import was still running put "Synced with
//  iCloud" over the import, and a failure one event raised kept an
//  overlapping event's success from stamping its time. These cases hand the
//  reducer overlapping events, in both orders, the way the mirroring observer
//  would, each built from its kind so that an import, an export and a setup
//  are told apart as they are in the app.
//

import CloudKit
import CoreData
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Cloud sync event matching")
struct CloudSyncEventMatchingTests {
    /// Its own defaults suite, as `CloudSyncCoordinatorTests` gives each of
    /// its cases, and an account that can sync.
    private static func coordinator() throws -> CloudSyncCoordinator {
        let name = "CloudSyncEventMatchingTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        let coordinator = CloudSyncCoordinator(defaults: defaults, isSyncingThisLaunch: true)
        coordinator.status.account = .available
        return coordinator
    }

    /// The order the issue reproduced: the export ends first, while the
    /// import is still running.
    @Test("an export that ends while an import runs leaves the row syncing")
    func anEndLeavesTheOtherEventRunning() throws {
        let coordinator = try Self.coordinator()
        let anImport = MirroringEvent(.import)
        let anExport = MirroringEvent(.export)

        coordinator.apply(anImport.began)
        coordinator.apply(anExport.began)
        coordinator.apply(anExport.ended())

        #expect(coordinator.status.activity == .working)
        #expect(coordinator.status.lastSyncedAt != nil, "the export synced when it ended")

        coordinator.apply(anImport.ended())

        #expect(coordinator.status.activity == .idle)
    }

    /// A failure is not swallowed by a success beside it, and the success is
    /// not swallowed by the failure: the row says what went wrong, and the
    /// time the export earned is kept for when it says "Last synced" again.
    @Test(
        "a failure beside a success comes to the same row whichever ends first",
        arguments: [true, false]
    )
    func failureBesideASuccess(importEndsFirst: Bool) throws {
        let coordinator = try Self.coordinator()
        let anImport = MirroringEvent(.import)
        let anExport = MirroringEvent(.export)
        let refusal = CKError(.permissionFailure)

        coordinator.apply(anImport.began)
        coordinator.apply(anExport.began)
        if importEndsFirst {
            coordinator.apply(anImport.ended(error: refusal))
            coordinator.apply(anExport.ended())
        } else {
            coordinator.apply(anExport.ended())
            #expect(coordinator.status.activity == .working, "the import is still running")
            coordinator.apply(anImport.ended(error: refusal))
        }

        #expect(coordinator.status.activity == .failed(CloudSyncOutcome.reason(for: refusal)))
        #expect(coordinator.status.title == "Sync Problem")
        #expect(coordinator.status.lastSyncedAt != nil, "the export's success still counts")
    }

    /// A dropped connection under the import, while the export went through:
    /// the row waits for iCloud, and says when this device last synced.
    @Test("a transient failure beside a success waits for iCloud under the time the success earned")
    func transientBesideASuccess() throws {
        let coordinator = try Self.coordinator()
        let anImport = MirroringEvent(.import)
        let anExport = MirroringEvent(.export)

        coordinator.apply(anImport.began)
        coordinator.apply(anExport.began)
        coordinator.apply(anImport.ended(error: CKError(.networkUnavailable)))
        coordinator.apply(anExport.ended())

        #expect(coordinator.status.activity == .retrying)
        #expect(coordinator.status.lastSyncedAt != nil)
        #expect(coordinator.status.detail.contains("Last synced"))
    }

    @Test(
        "a finished import or export stamps the time, and a finished setup does not",
        arguments: [NSPersistentCloudKitContainer.EventType.import, .export, .setup]
    )
    func onlyAnImportOrAnExportStamps(type: NSPersistentCloudKitContainer.EventType) throws {
        let coordinator = try Self.coordinator()
        let event = MirroringEvent(type)

        coordinator.apply(event.began)
        coordinator.apply(event.ended())

        #expect(coordinator.status.activity == .idle)
        #expect((coordinator.status.lastSyncedAt != nil) == (type != .setup))
    }

    /// A setup is not a sync, and its end says nothing about the import
    /// still running beside it.
    @Test("a setup that ends beside an import stamps nothing and leaves the import running")
    func setUpBesideAnImport() throws {
        let coordinator = try Self.coordinator()
        let setup = MirroringEvent(.setup)
        let anImport = MirroringEvent(.import)

        coordinator.apply(setup.began)
        coordinator.apply(anImport.began)
        coordinator.apply(setup.ended())

        #expect(coordinator.status.activity == .working)
        #expect(coordinator.status.lastSyncedAt == nil)

        coordinator.apply(anImport.ended())

        #expect(coordinator.status.activity == .idle)
        #expect(coordinator.status.lastSyncedAt != nil)
    }

    /// An end with no beginning on record that began after the last round
    /// ended is a later attempt whose beginning went unheard: over a row at
    /// rest, it is a round of its own, as its beginning would have made it.
    @Test("an end whose beginning was never heard, begun after the last round, settles the row by itself")
    func anUnheardLaterAttempt() throws {
        let coordinator = try Self.coordinator()
        let refused = MirroringEvent(.export)
        coordinator.apply(refused.began)
        coordinator.apply(refused.ended(error: CKError(.permissionFailure)))

        coordinator.apply(MirroringEvent(.import).ended())

        #expect(coordinator.status.activity == .idle, "a later attempt clears the last failure")
        #expect(coordinator.status.lastSyncedAt != nil)
    }

    /// The observer is attached after the container is built, so an import
    /// a launch opens with can already be under way. An export that begins
    /// and fails while it runs ends a round before the import does, and the
    /// import's end, with no beginning on record, then finds nothing in
    /// flight. It ran beside the failed round, so its success joins that
    /// round rather than clearing what it raised.
    @Test("an end whose beginning was never heard, begun before the last round ended, keeps its failure")
    func anUnheardEarlierEventJoinsTheLastRound() throws {
        let coordinator = try Self.coordinator()
        let earlierImport = MirroringEvent(.import, startDate: .now.addingTimeInterval(-60))
        let refused = MirroringEvent(.export)
        let refusal = CKError(.permissionFailure)
        coordinator.apply(refused.began)
        coordinator.apply(refused.ended(error: refusal))

        coordinator.apply(earlierImport.ended())

        #expect(coordinator.status.activity == .failed(CloudSyncOutcome.reason(for: refusal)))
        #expect(coordinator.status.lastSyncedAt != nil, "the import did sync")
    }

    /// And while events are in flight, it joins them rather than closing
    /// the round under them.
    @Test("an end whose beginning was never heard does not settle a round still running")
    func anUnheardBeginningJoinsTheRound() throws {
        let coordinator = try Self.coordinator()
        let anImport = MirroringEvent(.import)

        coordinator.apply(anImport.began)
        coordinator.apply(MirroringEvent(.setup).ended())

        #expect(coordinator.status.activity == .working)

        coordinator.apply(anImport.ended())

        #expect(coordinator.status.activity == .idle)
    }

    /// An account that goes away takes the events in flight with it. An end
    /// that still comes is then one with no beginning on record; one that
    /// never did, kept, would hold the row on "Syncing…" through every round
    /// after it.
    @Test("losing the account forgets the events in flight")
    func pausingForgetsTheEventsInFlight() throws {
        let coordinator = try Self.coordinator()
        coordinator.apply(MirroringEvent(.export).began)

        coordinator.status.paused()
        coordinator.status.ready()
        let anImport = MirroringEvent(.import)
        coordinator.apply(anImport.began)
        coordinator.apply(anImport.ended())

        #expect(coordinator.status.activity == .idle)
    }
}

/// One mirroring event, as the observer hands over its two posts: as it
/// begins, and with an end date as it ends, both under one identifier and
/// carrying one start date, which is when the event is built unless a case
/// says otherwise.
private struct MirroringEvent {
    let pass: CloudSyncPass
    let type: NSPersistentCloudKitContainer.EventType

    init(_ type: NSPersistentCloudKitContainer.EventType, startDate: Date = .now) {
        pass = CloudSyncPass(id: UUID(), startDate: startDate)
        self.type = type
    }

    var began: CloudSyncEvent {
        CloudSyncEvent(pass: pass, outcome: CloudSyncOutcome(type: type, hasEnded: false, error: nil))
    }

    func ended(error: (any Error)? = nil) -> CloudSyncEvent {
        CloudSyncEvent(pass: pass, outcome: CloudSyncOutcome(type: type, hasEnded: true, error: error))
    }
}
