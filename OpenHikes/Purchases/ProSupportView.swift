//
//  ProSupportView.swift
//  OpenHikes
//
//  *OpenHikes Pro*: an optional subscription that supports the app and unlocks
//  its extra icons, by the owner's decision. Reached only from Settings: its
//  row (``SettingsProRow``) and a Pro icon (``AppIconSettings``). Never
//  presented on its own.
//
//  The copy says both halves, that every map and hiking feature is free and
//  that this unlocks the icons, and shows each icon, because App Review checks
//  a subscription's screen against what the subscription does. Anything else
//  put behind it has to be listed here.
//
//  `SubscriptionStoreView` words the price, the period, the renewal and the
//  trial, in the buyer's own language and with its plural rules, and decides
//  who can still take the introductory offer.
//
//  *Restore Purchases* is ours: Apple's own button reports success or failure,
//  and ``ProSubscriptionStore/restore()`` tells an account that owns nothing
//  from an App Store that never answered. Those want opposite things said to a
//  customer who may already be paying.
//

import Foundation
import OpenHikesShared
import StoreKit
import SwiftUI

struct ProSupportView: View {
    let store: ProSubscriptionStore

    @State private var message: String?
    /// Raised only by ``ProSubscriptionStore/RestoreOutcome/nothingToRestore``,
    /// which is the one outcome that has actually asked the App Store and been
    /// told this account owns nothing. Every other way a restore can end is a
    /// dismissal or an error, and neither may claim that.
    @State private var showNothingToRestore = false

    private static let headerGlyphSize: CGFloat = 44

    var body: some View {
        NavigationStack {
            SubscriptionStoreView(productIDs: [ProSubscriptionStore.productID]) {
                marketingContent
            }
            // The picker is for a group with more than one tier to choose
            // between; there is one product here, so a button is the whole
            // decision — and it is Apple's button, carrying Apple's price,
            // period and trial wording in the buyer's own language.
            .subscriptionStoreControlStyle(.prominentPicker)
            // App Review 3.1.2(a) wants the terms and the privacy policy on
            // the screen that takes the money, and a missing link here is one
            // of the more common in-app-purchase rejections. These are the
            // same two URLs the hand-built disclosure linked — see
            // ``MapPurchaseLinks``.
            .subscriptionStorePolicyDestination(
                url: MapPurchaseLinks.termsOfUse,
                for: .termsOfService
            )
            .subscriptionStorePolicyDestination(
                url: MapPurchaseLinks.privacyPolicy,
                for: .privacyPolicy
            )
            .storeButton(.visible, for: .policies)
            // Ours rather than `.storeButton(.visible, for: .restorePurchases)`
            // — see this file's header for why the distinction matters.
            .storeButton(.hidden, for: .restorePurchases)
            // `SubscriptionStoreView` draws a dismiss button of its own as
            // soon as it finds itself in a sheet, and this screen is only ever
            // in one. With the toolbar's `Close` below that made two controls
            // doing the same thing on the same screen — the unlabelled glyph
            // floating over the marketing copy, and the word in the navigation
            // bar. The toolbar one stays: it is titled, it sits where every
            // other sheet in the app puts its cancel, and it is beside the
            // `OpenHikes Pro` title a customer is matching against a charge.
            .storeButton(.hidden, for: .cancellation)
            // A glass bar rather than a `safeAreaInset`, for the reason
            // ``PhotoDiscoverySheet``'s selection bar gives: the system draws
            // the glass and handles the scroll edge, so the row stops carrying
            // a `.bar` material of its own above iOS 26.
            .glassBar(.bottom) { restoreRow }
            // The product's own name, as App Store Connect and
            // `OpenHikes.storekit` spell it: a customer reads this beside a
            // charge on their account and the two have to match.
            .navigationTitle("OpenHikes Pro")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DismissButton()
                }
            }
            .dismiss(when: store.isSubscribed)
        }
        .accessibilityIdentifier("pro-support-screen")
    }

    private var marketingContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "heart.circle.fill")
                .font(.system(size: Self.headerGlyphSize))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Support OpenHikes")
                .font(.title2.weight(.semibold))
            Text(
                """
                    OpenHikes is free, with every map and hiking feature included. OpenHikes Pro is an \
                    optional subscription that supports its development and unlocks extra app icons.
                    """
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            ProIconGallery()
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
    }

    /// Restore, and whatever a restore had to say. Both are ours — see this
    /// file's header.
    private var restoreRow: some View {
        VStack(spacing: 6) {
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("pro-message")
            }
            Button("Restore Purchases") {
                Task { await restore() }
            }
            .font(.subheadline)
            // A subheadline's glyphs are eighteen points tall and that is
            // exactly what the button was: 128 × 18, against the 44 × 44
            // Apple asks for and `performAccessibilityAudit` enforces.
            .minimumTapTarget()
            .disabled(!store.canRestore)
            .accessibilityIdentifier("pro-restore-button")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .alert("Nothing to Restore", isPresented: $showNothingToRestore) {
            Button("OK", role: .cancel) { /* dismiss */ }
        } message: {
            Text(
                """
                    No previous purchase was found for this Apple Account. If you bought Pro with a \
                    different account, sign in to that one and try again.
                    """
            )
        }
    }

    private func restore() async {
        message = nil
        let outcome = await store.restore()
        // A cancel is the one outcome that says nothing: the customer dismissed
        // the sheet themselves and already knows what they did.
        if outcome != .cancelled {
            (outcome == .restored ? HapticMoment.outcomeSucceeded : .outcomeFailed).play()
        }
        switch outcome {
        case .restored, .cancelled:
            // `.restored` closes the screen the same way a purchase does; a
            // cancel says nothing, because the user already knows what they
            // just did.
            break
        case .nothingToRestore:
            showNothingToRestore = true
        case .failed(let reason):
            // Deliberately not the alert above. The App Store was not reached,
            // so nothing is known about what this account owns — telling the
            // customer to sign in to another one would be a guess, and a
            // discouraging one to hand somebody who is already paying.
            message = String(localized: """
                Restore couldn’t be completed. \(reason) Nothing has \
                changed — you can try again in a moment.
                """)
        }
    }
}

#Preview {
    ProSupportView(store: ProSubscriptionStore(currentEntitlements: { false }))
}
