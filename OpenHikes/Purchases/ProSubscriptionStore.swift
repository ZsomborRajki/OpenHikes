//
//  ProSubscriptionStore.swift
//  OpenHikes
//
//  Whether this Apple Account has OpenHikes Pro, the optional subscription
//  that supports the app and unlocks its extra icons. The answer decides what
//  Settings' own row opens (``SettingsProRow``), when ``ProSupportView``
//  closes and which icons can be chosen (``AppIconController``), and nothing
//  else may read it.
//

import AsyncAlgorithms
import Foundation
import Observation
import OSLog
import StoreKit

/// What woke the subscription's listener: see
/// ``ProSubscriptionStore/start()``.
///
/// One listener reads both of StoreKit's sequences, merged, so it handles one
/// event at a time. Each event is only a hint that the answer may have moved:
/// `currentEntitlements` is the one answer the store publishes.
private enum SubscriptionEvent: Sendable {
    /// The end of a period, which `Transaction.updates` never reports: a
    /// renewal is a new transaction, and an expiry issues none.
    /// ``ProSubscriptionStore/sceneDidBecomeActive()`` is the backstop for a
    /// lapse that happened while the process was not running.
    case statusChanged
    /// Anything that issues or revises a transaction, such as a renewal, a
    /// refund or an interrupted purchase finishing. Verified and finished
    /// before the subscription is re-read.
    case transaction(VerificationResult<Transaction>)
}

@MainActor
@Observable
final class ProSubscriptionStore {
    /// The App Store product identifier for OpenHikes Pro.
    ///
    /// It never changes: it is recorded against every past purchase, and the
    /// same string is in `OpenHikes.storekit` and in App Store Connect. The
    /// `.maps` in it is from when the subscription unlocked maps. What a
    /// customer reads is ``ProSupportView``'s title.
    static let productID = "tappium.com.OpenHikes.pro.maps.monthly"

    /// What a tap on **Restore Purchases** turned out to be. Not a `Bool`,
    /// because only the re-read after `AppStore.sync()` can report an empty
    /// purchase history: a customer with no connection must not be told that
    /// no purchase was found. App Review requires that a purchase can be
    /// restored.
    enum RestoreOutcome: Equatable {
        /// The sync landed and this Apple Account owns the subscription.
        case restored
        /// The sync landed and it does not. The only outcome entitled to say
        /// that nothing was found.
        case nothingToRestore
        /// The password prompt was dismissed, or a restore was already
        /// running. Says nothing to the user: they know what they just did.
        case cancelled
        /// The App Store could not be reached, or refused. The answer is left
        /// as it was, because a failure to ask is not an answer.
        case failed(String)
    }

    /// `false` until StoreKit has answered, too: until then Settings offers the
    /// subscription's screen, which closes itself for a subscriber.
    private(set) var isSubscribed = false
    /// Set while a restore is in flight, so that Restore cannot start a
    /// second one. A purchase never sets it: it runs inside the screen's
    /// `SubscriptionStoreView`, and the store hears of it only when the
    /// transaction arrives.
    private(set) var isWorking = false

    /// Never gated on the product having loaded: a returning subscriber whose
    /// product query failed is exactly the person who needs the button.
    var canRestore: Bool { !isWorking }

    /// Reads every ``SubscriptionEvent`` for the life of the process, as the
    /// store does.
    private var listenerTask: Task<Void, Never>?
    /// How many reads ``refresh()`` has started, so each one knows its place.
    @ObservationIgnored private var refreshesStarted = 0
    /// The place of the newest read that has published — see ``refresh()``.
    @ObservationIgnored private var newestPublishedRefresh = 0
    private static let logger = Logger(subsystem: "OpenHikes", category: "Purchases")

    /// Injectable so a suite can drive the store without StoreKit. The default
    /// reads the real one.
    private let currentEntitlements: @Sendable () async -> Bool
    /// The other half of that seam. `AppStore.sync()` never returns under
    /// `xcodebuild test`, so a suite that called the real one would hang the
    /// whole hosted bundle.
    private let syncPurchases: @Sendable () async throws -> Void

    init(
        currentEntitlements: @escaping @Sendable () async -> Bool = {
            await ProSubscriptionStore.hasProEntitlement()
        },
        syncPurchases: @escaping @Sendable () async throws -> Void = {
            try await AppStore.sync()
        }
    ) {
        self.currentEntitlements = currentEntitlements
        self.syncPurchases = syncPurchases
    }

    /// Resolves the subscription and begins listening for changes.
    ///
    /// The listener is started before the first resolve, as StoreKit
    /// documents: a transaction that arrives while the first query is in
    /// flight would otherwise be missed until the next launch.
    func start() {
        guard listenerTask == nil else { return }
        listenerTask = Task { [weak self] in
            let events = merge(
                Transaction.updates.map { update in SubscriptionEvent.transaction(update) },
                Product.SubscriptionInfo.Status.updates.map { _ in SubscriptionEvent.statusChanged }
            )
            for await event in events {
                guard let self else { return }
                switch event {
                case .statusChanged:
                    await refresh()
                case .transaction(let update):
                    await handle(update)
                }
            }
        }
        Task { await refresh() }
    }

    /// Re-reads the subscription on every foreground. It can lapse, or be
    /// canceled or refunded elsewhere, while the app is not running, which
    /// leaves nothing for the listener. It is a cheap local query and asks for
    /// no password.
    func sceneDidBecomeActive() {
        Task { await refresh() }
    }

    /// Re-reads the subscription and publishes it, unless a read that started
    /// later has already published. Reads are not serialized and nothing
    /// orders their answers, so an older one could take a finished purchase
    /// back.
    ///
    /// The rule is "no older answer replaces a newer one", not "only the
    /// newest read may publish", which would leave the store on its previous
    /// answer for as long as the newest read failed to come back.
    func refresh() async {
        refreshesStarted += 1
        let ordinal = refreshesStarted
        let entitled = await currentEntitlements()
        guard ordinal > newestPublishedRefresh else {
            Self.logger.info("Dropped a subscription read that a newer one had already answered")
            return
        }
        newestPublishedRefresh = ordinal
        isSubscribed = entitled
    }

    func restore() async -> RestoreOutcome {
        guard !isWorking else { return .cancelled }
        isWorking = true
        defer { isWorking = false }
        do {
            try await syncPurchases()
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            Self.logger.error(
                "Restore failed: \(error.localizedDescription, privacy: .public)"
            )
            return .failed(error.localizedDescription)
        }
        await refresh()
        // From the published answer, not this read's own, which ``refresh()``
        // drops when a later read has already published. The screen closes on
        // `isSubscribed`, so `.restored` beside a store that says otherwise
        // would report a success it does not show.
        return isSubscribed ? .restored : .nothingToRestore
    }

    private func handle(_ update: VerificationResult<Transaction>) async {
        guard let transaction = Self.verified(update) else { return }
        await transaction.finish()
        await refresh()
    }

    private static func verified(_ result: VerificationResult<Transaction>) -> Transaction? {
        guard case .verified(let transaction) = result else {
            Self.logger.error("Ignoring an unverified transaction")
            return nil
        }
        return transaction
    }

    private static func hasProEntitlement() async -> Bool {
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard transaction.productID == productID else { continue }
            guard transaction.revocationDate == nil else { continue }
            return true
        }
        return false
    }

    // MARK: - Ended

    /// One of the App Store's records of the subscription: a customer has one
    /// of their own, and another for each family member who shares theirs.
    struct Standing {
        let state: Product.SubscriptionInfo.RenewalState
        /// Whether the App Store has signed a reason for the expiry.
        let hasExpirationReason: Bool
    }

    /// Whether the App Store says the subscription is over, which is a
    /// narrower thing than ``isSubscribed`` being false: an account that never
    /// had one, and an App Store that does not answer, both say no here.
    static func hasEnded() async -> Bool {
        guard await !hasProEntitlement(),
              case .verified(let latest) = await Transaction.latest(for: productID),
              let group = latest.subscriptionGroupID,
              let statuses = try? await Product.SubscriptionInfo.status(for: group)
        else { return false }
        return isOver(statuses.map { status in
            guard case .verified(let renewal) = status.renewalInfo else {
                return Standing(state: status.state, hasExpirationReason: false)
            }
            return Standing(state: status.state, hasExpirationReason: renewal.expirationReason != nil)
        })
    }

    /// Every record revoked, or expired with the App Store's reason. A device
    /// without signal passes the end of a period before it hears of the
    /// renewal, so an expiry with no reason is not yet an end. Nor is a
    /// payment being tried again.
    static func isOver(_ standings: [Standing]) -> Bool {
        !standings.isEmpty && standings.allSatisfy { standing in
            standing.state == .revoked || (standing.state == .expired && standing.hasExpirationReason)
        }
    }
}
