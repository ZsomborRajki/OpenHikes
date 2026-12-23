//
//  ProSubscriptionStore.swift
//  OpenHikes
//
//  Whether this Apple Account has OpenHikes Pro, the optional subscription that
//  supports the app and unlocks its extra icons. The answer decides what
//  Settings' own row opens (``SettingsProRow``), when ``ProSupportView`` closes
//  and which icons can be chosen (``AppIconController``), and nothing else may
//  read it.
//

import AsyncAlgorithms
import Foundation
import Observation
import OSLog
import StoreKit

/// What woke the subscription's listener — see ``ProSubscriptionStore/start()``.
///
/// One listener reads both of StoreKit's sequences, merged, so the store keeps
/// one task for the life of the process rather than one per sequence, and
/// handles one event at a time: a status change that lands while a
/// transaction is being finished waits for it instead of resolving beside it.
/// Neither kind decides the answer itself: each is a hint that it may have
/// moved, and `currentEntitlements` is the one answer the store publishes.
private enum SubscriptionEvent: Sendable {
    /// The end of a period, which `Transaction.updates` never reports: a
    /// renewal is a new transaction, and an expiry issues none.
    /// ``ProSubscriptionStore/sceneDidBecomeActive()`` is the backstop for a
    /// lapse that happened while the process was not running.
    case statusChanged
    /// Anything that issues or revises a transaction — a renewal, a refund, a
    /// family-sharing grant, an interrupted purchase finishing. Verified and
    /// finished before the subscription is re-read.
    case transaction(VerificationResult<Transaction>)
}

/// Drives the subscription's screen and its row in Settings. Created once by
/// ``OpenHikesModel`` and read from SwiftUI bodies.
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

    /// What a tap on **Restore Purchases** turned out to be.
    ///
    /// A `Bool` cannot say this, and saying it wrongly is expensive. Restoring
    /// is two steps — `AppStore.sync()`, then a re-read of what this account
    /// owns — and only the *second* one can report an empty purchase history.
    /// Collapsing them meant an offline device, an unreachable App Store or a
    /// failed authentication all arrived on the screen as "no previous
    /// purchase was found for this Apple Account", which told a paying
    /// customer to go and sign in to a different account over a dropped
    /// connection.
    ///
    /// The restore path exists to satisfy App Review's requirement that a
    /// restorable purchase be restorable, so it is a customer contract as much
    /// as a feature: reporting its failures accurately is part of honouring it.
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
        /// exactly as it was — a failure to *ask* is not an answer.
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

    /// Whether the Restore button is live. Never gated on the product having
    /// loaded: a returning subscriber whose product query failed is exactly the
    /// person who needs the button.
    var canRestore: Bool { !isWorking }

    /// Reads every ``SubscriptionEvent`` for the life of the process.
    ///
    /// Never cancelled: the store is created once by ``OpenHikesModel`` and
    /// lives as long as the process, and a `deinit` cannot touch a main-actor
    /// property anyway. `guard listenerTask == nil` is what keeps ``start()``
    /// from opening a second one.
    private var listenerTask: Task<Void, Never>?
    /// How many reads ``refresh()`` has started, so each one knows its place.
    @ObservationIgnored private var refreshesStarted = 0
    /// The place of the newest read that has published — see ``refresh()``.
    @ObservationIgnored private var newestPublishedRefresh = 0
    private static let logger = Logger(subsystem: "OpenHikes", category: "Purchases")

    /// Injectable so a suite can drive the store without StoreKit. The default
    /// reads the real one.
    private let currentEntitlements: @Sendable () async -> Bool
    /// The other half of that seam, and the one ``restore()`` is built on.
    ///
    /// `AppStore.sync()` never returns under `xcodebuild test` — observed
    /// still running after ten minutes — so a suite calling the real one would
    /// hang the whole hosted bundle rather than fail a single test. Behind
    /// this closure, every branch of ``restore()`` is reachable without an App
    /// Store: the throw is a thrown error, and the subscription the sync would
    /// have revealed is whatever `currentEntitlements` is set to answer next.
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
    /// Called once at launch. The listener is started *before* the first
    /// resolve, which is the order StoreKit documents: a transaction that
    /// arrives while the initial query is in flight — an interrupted purchase
    /// finishing, a family-sharing grant — would otherwise be missed until the
    /// next launch. `merge` opens the two sequences from tasks of its own
    /// once the listener asks it for a first event, so they are opened
    /// alongside that query rather than strictly ahead of it; a foreground
    /// launch resolves again as the scene becomes active, through
    /// ``sceneDidBecomeActive()``.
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

    /// Re-resolves on every foreground.
    ///
    /// A subscription can lapse while the app is not running, and can be
    /// cancelled or refunded entirely outside it — in the App Store, or on
    /// another device. Neither leaves anything for the listener to receive
    /// in *this* process, so the subscription is re-read whenever the app comes
    /// back. It is a cheap local query and does not prompt for a password.
    func sceneDidBecomeActive() {
        Task { await refresh() }
    }

    /// Re-reads the subscription and publishes it, unless a read that started
    /// later has already published.
    ///
    /// Reads are not serialized: launch, every foreground, a restore and the
    /// listener (which is how a finished purchase arrives) each start one, and
    /// nothing orders their answers. Publishing whichever answer arrived last
    /// let an older read finish after a purchase's and take it back — or, the
    /// other way round, keep a lapsed one.
    ///
    /// The rule is "no older answer replaces a newer one", not "only the
    /// newest read may publish". The second would leave the store on its
    /// previous answer for as long as the newest read failed to come back;
    /// under this one, a read that returns before any newer one is still the
    /// best answer there is, and is published.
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
        // From the published answer, not this read's own. When a read that
        // started later has already published, ``refresh()`` drops this one,
        // and the newer answer is what the store shows. The screen closes on
        // `isSubscribed`, so `.restored` beside a store that says otherwise
        // would report a success the screen does not show.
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
