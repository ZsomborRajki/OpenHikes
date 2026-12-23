//
//  ProSubscriptionEndedTests.swift
//  OpenHikesTests
//
//  What counts as the App Store saying that a subscription is over. A wrong
//  yes takes the icon off somebody who is paying.
//

@testable import OpenHikes
import StoreKit
import Testing

@MainActor
@Suite("Pro subscription, ended")
struct ProSubscriptionEndedTests {
    private typealias Standing = ProSubscriptionStore.Standing

    private static let expired = Standing(state: .expired, hasExpirationReason: true)
    private static let revoked = Standing(state: .revoked, hasExpirationReason: false)

    @Test("an expiry with the App Store's reason, or a refund, is the end")
    func ended() {
        #expect(ProSubscriptionStore.isOver([Self.expired]))
        #expect(ProSubscriptionStore.isOver([Self.revoked]))
        #expect(ProSubscriptionStore.isOver([Self.expired, Self.revoked]))
    }

    /// The period has run out by this device's clock, and no renewal has
    /// arrived to say otherwise.
    @Test("an expiry with no reason is a device that has not heard yet")
    func expiryWithoutReasonIsNotTheEnd() {
        #expect(!ProSubscriptionStore.isOver([Standing(state: .expired, hasExpirationReason: false)]))
    }

    @Test("a payment being tried again is not the end")
    func billingTroubleIsNotTheEnd() {
        #expect(!ProSubscriptionStore.isOver([Standing(state: .inBillingRetryPeriod, hasExpirationReason: true)]))
        #expect(!ProSubscriptionStore.isOver([Standing(state: .inGracePeriod, hasExpirationReason: false)]))
        #expect(!ProSubscriptionStore.isOver([Standing(state: .subscribed, hasExpirationReason: false)]))
    }

    @Test("one family member's subscription is enough to keep it")
    func familySharing() {
        let shared = Standing(state: .subscribed, hasExpirationReason: false)
        #expect(!ProSubscriptionStore.isOver([Self.expired, shared]))
    }

    @Test("no record at all is not an end")
    func noRecord() {
        #expect(!ProSubscriptionStore.isOver([]))
    }
}
