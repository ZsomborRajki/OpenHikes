//
//  ProSubscriptionStoreTests.swift
//  OpenHikesTests
//
//  The lifecycle of the one subsystem in this app that takes money: free →
//  subscribed → lapsed.
//
//  Driven entirely through the injected `currentEntitlements` closure, which
//  is why that seam exists. Nothing here reaches StoreKit, and four measured
//  constraints say why the rest of the store cannot be covered.
//
//  1. `StoreKitTest` does not compile into this bundle: warnings as errors
//     reach the Clang module build, and Apple's own `SKTestTransaction.h` uses
//     a type Apple deprecated in iOS 18.
//  2. Even with that error waived, `SKTestSession` does not attach under
//     `xcodebuild test`. The session constructs, but `storefront` is empty and
//     storekitd talks to the Sandbox server, so nothing can put a transaction
//     in `Transaction.currentEntitlements`.
//  3. `AppStore.sync()` never returns in this environment. Every branch above
//     it is covered by ``ProSubscriptionStoreRestoreTests``, through its seam.
//  4. `start()` does resolve through the seam, and is covered by
//     ``ProSubscriptionStoreLaunchTests``.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

@MainActor
@Suite("Pro subscription lifecycle", .serialized)
struct ProSubscriptionStoreTests {
    /// Recorded against every past purchase: another string would show every
    /// subscriber as not subscribed.
    @Test("the product is the one every purchase was made of")
    func productIDIsStable() {
        #expect(ProSubscriptionStore.productID == "tappium.com.OpenHikes.pro.maps.monthly")
    }

    @Test("a store that has not asked yet says not subscribed")
    func startsNotSubscribed() {
        #expect(!ProSubscriptionStore(currentEntitlements: { true }).isSubscribed)
    }

    /// Free → subscribed → lapsed, against one store, in the order a customer
    /// actually moves through it.
    ///
    /// StoreKit raises no transaction when a subscription expires, so the last
    /// leg can only arrive from a re-resolve.
    @Test("a subscription that is bought and then lapses moves both ways")
    func freeThenSubscribedThenExpired() async {
        let entitled = Mutex(false)
        let store = ProSubscriptionStore(currentEntitlements: { entitled.withLock { $0 } })

        await store.refresh()
        #expect(!store.isSubscribed)

        entitled.withLock { $0 = true }
        await store.refresh()
        #expect(store.isSubscribed)

        entitled.withLock { $0 = false }
        await store.refresh()
        #expect(!store.isSubscribed)
    }

    /// The backstop for a lapse that happened while the process was not
    /// running: nothing is delivered to a listener that did not exist, so
    /// coming back to the foreground has to ask again.
    @Test("returning to the foreground re-resolves the subscription")
    func sceneDidBecomeActiveReResolves() async {
        let entitled = Mutex(true)
        let store = ProSubscriptionStore(currentEntitlements: { entitled.withLock { $0 } })

        await store.refresh()
        #expect(store.isSubscribed)

        entitled.withLock { $0 = false }
        store.sceneDidBecomeActive()
        await settleDelegateHop(until: "the foreground re-resolve to land") { !store.isSubscribed }

        #expect(!store.isSubscribed)
    }
}
