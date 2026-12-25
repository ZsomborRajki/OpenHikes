//
//  CloudSyncImportWaitTests.swift
//  OpenHikesTests
//
//  When `CloudSyncCoordinator` says that iCloud has told this device what it
//  holds. What waits for it deletes what the synced hikes do not claim, so
//  every case with no such answer has to run nothing.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Waiting for iCloud's import")
struct CloudSyncImportWaitTests {
    private let defaults = Scratch.defaults()

    private func launch(account: CloudAccountStatus = .available) -> CloudSyncCoordinator {
        CloudSyncCoordinator(defaults: defaults, isSyncingThisLaunch: true, accountStatus: { account })
    }

    private func post(_ outcome: CloudSyncOutcome, to coordinator: CloudSyncCoordinator) {
        let pass = CloudSyncPass(id: UUID(), startDate: .now)
        coordinator.apply(CloudSyncEvent(pass: pass, outcome: .began))
        coordinator.apply(CloudSyncEvent(pass: pass, outcome: outcome))
    }

    /// A deletion comes with an import of its own, however long after the first.
    @Test("every finished import runs what waits for one")
    func everyFinishedImportRunsIt() {
        let coordinator = launch()
        var runs = 0
        coordinator.afterImports { runs += 1 }
        #expect(runs == 0)

        post(.imported, to: coordinator)
        post(.imported, to: coordinator)

        #expect(runs == 2)
    }

    /// No network and nobody signed in are both a failure here, and an import
    /// that never ends is only ever a beginning.
    @Test(
        "nothing else runs it, and the next import still does",
        arguments: [
            CloudSyncOutcome.began, .failed("iCloud storage is full."), .setUpFinished, .succeeded,
            .transientFailure("The Internet connection appears to be offline."),
        ]
    )
    func nothingElseRunsIt(outcome: CloudSyncOutcome) {
        let coordinator = launch()
        var runs = 0
        coordinator.afterImports { runs += 1 }

        post(outcome, to: coordinator)
        #expect(runs == 0)

        post(.imported, to: coordinator)
        #expect(runs == 1)
    }

    /// The hikes can come back over more than one import, and a hike made while
    /// signed out keeps the library from looking empty.
    @Test("the first launch that imports after there was no account runs nothing, and the one after it does")
    func theReturnOfAnAccountIsWaitedOut() async {
        let signedOut = launch(account: .noAccount)
        signedOut.start()
        await signedOut.accountCheckLanded()

        for (runsExpected, launch) in [launch(), launch()].enumerated() {
            var runs = 0
            launch.afterImports { runs += 1 }
            post(.imported, to: launch)
            post(.imported, to: launch)
            #expect(runs == runsExpected * 2)
        }
    }

    @Test("an account that comes back during the launch runs nothing in it")
    func signingInDuringTheLaunchRunsNothing() async {
        let coordinator = launch(account: .noAccount)
        var runs = 0
        coordinator.afterImports { runs += 1 }
        coordinator.start()
        await coordinator.accountCheckLanded()

        post(.imported, to: coordinator)
        post(.imported, to: coordinator)

        #expect(runs == 0)
    }
}
