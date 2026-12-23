//
//  AppIconController.swift
//  OpenHikes
//
//  Which icon the app wears, and the one place it is changed. The icons are
//  the only thing in the app that asks whether somebody subscribes
//  (*Platform contracts* in `AGENTS.md`).
//
//  When the subscription ends the standard icon comes back, by the owner's
//  decision, and only on the App Store's word that it has ended
//  (``ProSubscriptionStore/hasEnded()``): ``ProSubscriptionStore/isSubscribed``
//  is also false for a renewal this device has not heard of yet, as on a week
//  without signal.
//

import Observation
import OSLog
import UIKit

/// The part of `UIApplication` an icon is changed through, so that a suite
/// never changes the icon of the simulator it runs on.
@MainActor
protocol AppIconSetting: AnyObject {
    var supportsAlternateIcons: Bool { get }
    var alternateIconName: String? { get }

    func setAlternateIconName(_ alternateIconName: String?) async throws
}

extension UIApplication: AppIconSetting {}

@MainActor
@Observable
final class AppIconController {
    enum Outcome: Equatable {
        case changed
        /// It is the icon already, or another change is still on its way.
        case unchanged
        case needsPro
        case failed
    }

    /// The standard one until the scene is first active: the model is built
    /// before there is a `UIApplication` to ask.
    private(set) var choice = AppIconChoice.standard

    /// Whether this device can change its icon at all.
    var isSupported: Bool { application().supportsAlternateIcons }

    @ObservationIgnored private var isChanging = false
    @ObservationIgnored private let subscription: ProSubscriptionStore
    @ObservationIgnored private let application: @MainActor () -> any AppIconSetting
    @ObservationIgnored private let subscriptionHasEnded: @Sendable () async -> Bool
    private static let logger = Logger(subsystem: "OpenHikes", category: "AppIcon")

    init(
        subscription: ProSubscriptionStore,
        application: @escaping @MainActor () -> any AppIconSetting = { UIApplication.shared },
        subscriptionHasEnded: @escaping @Sendable () async -> Bool = { await ProSubscriptionStore.hasEnded() }
    ) {
        self.subscription = subscription
        self.application = application
        self.subscriptionHasEnded = subscriptionHasEnded
    }

    func choose(_ icon: AppIconChoice) async -> Outcome {
        guard !icon.needsPro || subscription.isSubscribed else { return .needsPro }
        return await wear(icon)
    }

    /// Nothing is asked of the App Store for the standard icon, which is
    /// almost everybody's.
    func sceneDidBecomeActive() {
        choice = AppIconChoice(alternateIconName: application().alternateIconName)
        guard choice.needsPro else { return }
        Task { await returnToStandardIfEnded() }
    }

    /// A change the system refuses is tried again the next time the scene is
    /// active.
    func returnToStandardIfEnded() async {
        guard choice.needsPro, await subscriptionHasEnded() else { return }
        // Bought again while the App Store was answering.
        guard !subscription.isSubscribed else { return }
        _ = await wear(.standard)
    }

    private func wear(_ icon: AppIconChoice) async -> Outcome {
        guard icon != choice, !isChanging else { return .unchanged }
        isChanging = true
        defer { isChanging = false }
        do {
            try await application().setAlternateIconName(icon.alternateIconName)
        } catch {
            Self.logger.error("The icon was not changed: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
        choice = icon
        return .changed
    }
}
