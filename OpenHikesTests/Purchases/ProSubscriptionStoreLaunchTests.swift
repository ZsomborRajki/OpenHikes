//
//  ProSubscriptionStoreLaunchTests.swift
//  OpenHikesTests
//
//  What ``ProSubscriptionStore/start()`` does the one time it is called.
//
//  These are the only tests in the bundle that touch StoreKit: `start()` opens
//  `Transaction.updates` and `Product.SubscriptionInfo.Status.updates`, real
//  framework sequences however thoroughly the rest is stubbed. A StoreKit call
//  with no store behind it hangs rather than returning, and a hang would take
//  the whole host down, so the suite has a time limit. It is a backstop, not an
//  assertion about latency.
//
//  The two iterators and the merge reading them are never cancelled, because
//  the store lives as long as the process, so each test here leaves a pair
//  parked for whatever suite runs next.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

@MainActor
@Suite("Pro subscription launch", .serialized, .timeLimit(.minutes(1)))
struct ProSubscriptionStoreLaunchTests {
    @Test("starting the store resolves the subscription and publishes it")
    func startResolvesAndPublishes() async {
        let store = ProSubscriptionStore(currentEntitlements: { true })
        #expect(!store.isSubscribed)

        store.start()

        await settleDelegateHop(until: "the launch resolve to land") { store.isSubscribed }
        #expect(store.isSubscribed)
    }

    /// The guard that stops a second `start()` opening a second listener,
    /// which would finish every transaction twice and re-resolve on every
    /// renewal twice.
    ///
    /// Counted through the resolve rather than the listeners, which are
    /// private: one `start()` resolves once. The explicit `refresh()` at the
    /// end is the barrier — it is awaited, and both stray tasks would have
    /// been enqueued on this actor before it, so a broken guard could not
    /// still be pending by the time it returns.
    @Test("starting twice resolves once")
    func startIsIdempotent() async {
        let resolves = Mutex(0)
        let store = ProSubscriptionStore(
            currentEntitlements: {
                resolves.withLock { $0 += 1 }
                return true
            }
        )

        store.start()
        store.start()
        await settleDelegateHop(until: "the launch resolve to land") { store.isSubscribed }
        await store.refresh()

        #expect(resolves.withLock { $0 } == 2)
    }
}
