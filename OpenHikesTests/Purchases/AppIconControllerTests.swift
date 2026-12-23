//
//  AppIconControllerTests.swift
//  OpenHikesTests
//
//  Who may wear which icon, and when a Pro icon is taken off.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

@MainActor
@Suite("App icon controller")
struct AppIconControllerTests {
    /// The part of `UIApplication` the controller uses, with a system that can
    /// refuse a change.
    private final class StubIcon: AppIconSetting {
        struct Refused: Error {}

        let supportsAlternateIcons = true
        var alternateIconName: String?
        var refuses = false
        private(set) var changes = 0

        init(_ icon: AppIconChoice = .standard) {
            alternateIconName = icon.alternateIconName
        }

        func setAlternateIconName(_ alternateIconName: String?) throws {
            changes += 1
            if refuses { throw Refused() }
            self.alternateIconName = alternateIconName
        }
    }

    private func subscription(_ isSubscribed: Bool) async -> ProSubscriptionStore {
        let store = ProSubscriptionStore(currentEntitlements: { isSubscribed })
        await store.refresh()
        return store
    }

    private func controller(
        wearing icon: StubIcon,
        isSubscribed: Bool,
        hasEnded: Bool = false
    ) async -> AppIconController {
        let controller = AppIconController(
            subscription: await subscription(isSubscribed),
            application: { icon },
            subscriptionHasEnded: { hasEnded }
        )
        controller.sceneDidBecomeActive()
        return controller
    }

    // MARK: - Choosing

    @Test("a subscriber can wear every icon", arguments: AppIconChoice.proIcons)
    func subscriberChooses(icon: AppIconChoice) async {
        let system = StubIcon()
        let icons = await controller(wearing: system, isSubscribed: true)

        #expect(await icons.choose(icon) == .changed)
        #expect(system.alternateIconName == icon.rawValue)
        #expect(icons.choice == icon)
    }

    @Test("without the subscription a Pro icon is not worn", arguments: AppIconChoice.proIcons)
    func proIconNeedsPro(icon: AppIconChoice) async {
        let system = StubIcon()
        let icons = await controller(wearing: system, isSubscribed: false)

        #expect(await icons.choose(icon) == .needsPro)
        #expect(system.changes == 0)
        #expect(icons.choice == .standard)
    }

    @Test("the standard icon is always there to go back to")
    func standardIsAlwaysAllowed() async {
        let system = StubIcon(.synthwave)
        let icons = await controller(wearing: system, isSubscribed: false)

        #expect(await icons.choose(.standard) == .changed)
        #expect(system.alternateIconName == nil)
        #expect(icons.choice == .standard)
    }

    /// The system puts up an alert for every change it is asked for.
    @Test("choosing the icon that is worn asks the system for nothing")
    func sameIconIsNoChange() async {
        let system = StubIcon(.contours)
        let icons = await controller(wearing: system, isSubscribed: true)

        #expect(await icons.choose(.contours) == .unchanged)
        #expect(system.changes == 0)
    }

    @Test("a change the system refuses leaves the icon as it was")
    func refusedChange() async {
        let system = StubIcon()
        system.refuses = true
        let icons = await controller(wearing: system, isSubscribed: true)

        #expect(await icons.choose(.trailMap) == .failed)
        #expect(icons.choice == .standard)
    }

    // MARK: - The end of a subscription

    @Test("the icon the phone already wears is read when the app comes to the front")
    func readsTheWornIcon() async {
        let icons = await controller(wearing: StubIcon(.pixelHiker), isSubscribed: true)
        #expect(icons.choice == .pixelHiker)
    }

    @Test("a subscription the App Store says has ended brings the standard icon back")
    func endedSubscriptionReturnsToStandard() async {
        let system = StubIcon(.alpenglow)
        let icons = await controller(wearing: system, isSubscribed: false, hasEnded: true)

        await settleDelegateHop(until: "the standard icon is back") { icons.choice == .standard }
        #expect(system.alternateIconName == nil)
    }

    /// Not subscribed is also what a week without signal reads as.
    @Test("a subscription that is only not confirmed keeps its icon")
    func unconfirmedSubscriptionKeepsItsIcon() async {
        let system = StubIcon(.alpenglow)
        let icons = await controller(wearing: system, isSubscribed: false, hasEnded: false)

        await icons.returnToStandardIfEnded()
        #expect(system.changes == 0)
        #expect(icons.choice == .alpenglow)
    }

    @Test("a hiker who has subscribed again keeps the icon")
    func subscribedAgainKeepsTheIcon() async {
        let system = StubIcon(.alpenglow)
        let icons = await controller(wearing: system, isSubscribed: true, hasEnded: true)

        await icons.returnToStandardIfEnded()
        #expect(system.changes == 0)
        #expect(icons.choice == .alpenglow)
    }

    @Test("a refused return to the standard icon is tried again")
    func refusedReturnIsRetried() async {
        let system = StubIcon(.starTrails)
        system.refuses = true
        let icons = await controller(wearing: system, isSubscribed: false, hasEnded: true)
        await settleDelegateHop(until: "the first try") { system.changes == 1 }
        #expect(icons.choice == .starTrails)

        system.refuses = false
        icons.sceneDidBecomeActive()
        await settleDelegateHop(until: "the standard icon is back") { icons.choice == .standard }
        #expect(system.alternateIconName == nil)
    }

    @Test("the App Store is asked nothing about the standard icon")
    func standardIconAsksNothing() async {
        let asked = Mutex(0)
        let icons = AppIconController(
            subscription: await subscription(false),
            application: { StubIcon() },
            subscriptionHasEnded: {
                asked.withLock { $0 += 1 }
                return true
            }
        )
        icons.sceneDidBecomeActive()
        await icons.returnToStandardIfEnded()
        #expect(asked.withLock { $0 } == 0)
    }
}
