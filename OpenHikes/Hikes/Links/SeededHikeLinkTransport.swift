//
//  SeededHikeLinkTransport.swift
//  OpenHikes
//
//  A stand-in for the links' records, for UI automation alone: a launch
//  running tests gets no publisher and so no *Share Link*, because a link
//  made from a test would be a record in the public database. A scenario
//  names this one with `--ui-test-hike-link=<scenario>`, and no shipping
//  build contains it.
//

#if DEBUG
import Foundation

nonisolated struct SeededHikeLinkTransport: HikeLinkPublishing {
    enum Scenario: String, CaseIterable {
        /// Every save and delete lands.
        case seeded = "seeded"
        /// Every save and delete lands, a moment after it is asked, so the
        /// *Share* tile turns long enough to be seen.
        case slow = "slow"
        /// Every save fails as a lost connection does, and every delete
        /// lands.
        case unreachable = "unreachable"

        init?(argument: String?) {
            guard let argument, let named = Self(rawValue: argument) else { return nil }
            self = named
        }
    }

    let scenario: Scenario

    @concurrent
    func checkAccount() async {
        // Every scenario has an account.
    }

    @concurrent
    func publish(_: Data, as _: String) async throws(HikeLinkFailure) {
        switch scenario {
        case .seeded:
            return
        case .slow:
            // A stand-in's latency, not a test's barrier: the suite waits on
            // the alerts, whatever this takes.
            try? await Task.sleep(for: .seconds(2))
        case .unreachable:
            throw .unreachable
        }
    }

    @concurrent
    func exists(_: String) async -> Bool {
        // Nothing is ever taken down here.
        true
    }

    @concurrent
    func withdraw(_ linkIDs: [String]) async -> HikeLinkWithdrawal {
        // Every scenario's deletes land.
        HikeLinkWithdrawal(gone: Set(linkIDs))
    }
}
#endif
