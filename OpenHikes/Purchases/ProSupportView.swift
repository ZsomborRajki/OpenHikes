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
    /// Raised only by ``ProSubscriptionStore/RestoreOutcome/nothingToRestore``:
    /// no other ending says anything about what this account owns.
    @State private var showNothingToRestore = false

    private static let headerGlyphSize: CGFloat = 44

    var body: some View {
        NavigationStack {
            SubscriptionStoreView(productIDs: [ProSubscriptionStore.productID]) {
                marketingContent
            }
            .subscriptionStoreControlStyle(.prominentPicker)
            // App Review 3.1.2(a) wants both policy links on the purchase screen.
            // StoreKit gives each policy link only the height of its text
            // (14 pt on iOS 27). The bar gives each a full tap target.
            .storeButton(.hidden, for: .policies)
            // Ours stands in for it: see this file's header.
            .storeButton(.hidden, for: .restorePurchases)
            // Or it draws a dismiss button of its own in a sheet, beside the
            // toolbar's.
            .storeButton(.hidden, for: .cancellation)
            .glassBar(.bottom) { supportBar }
            // As App Store Connect and `OpenHikes.storekit` spell it, for a
            // customer matching it against a charge on their account.
            .navigationTitle("OpenHikes Pro")
            .navigationBarTitleDisplayMode(.inline)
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

    @ViewBuilder private var policyLinks: some View {
        Link(destination: MapPurchaseLinks.termsOfUse) {
            Text("Terms of Service").minimumTapTarget()
        }
        .accessibilityIdentifier("pro-terms-link")
        Link(destination: MapPurchaseLinks.privacyPolicy) {
            Text("Privacy Policy").minimumTapTarget()
        }
        .accessibilityIdentifier("pro-privacy-link")
    }

    private var supportBar: some View {
        VStack(spacing: 6) {
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("pro-message")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { policyLinks }
                VStack(spacing: 0) { policyLinks }
            }
            .font(.footnote)
            .multilineTextAlignment(.center)
            Button("Restore Purchases") {
                Task { await restore() }
            }
            .font(.subheadline)
            .minimumTapTarget()
            // Never by the product having loaded: a returning subscriber whose
            // product query failed is exactly the person who needs the button.
            .disabled(store.isWorking)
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
        if outcome != .cancelled {
            (outcome == .restored ? HapticMoment.outcomeSucceeded : .outcomeFailed).play()
        }
        switch outcome {
        case .restored, .cancelled:
            // `.restored` closes the screen, through `isSubscribed`.
            break
        case .nothingToRestore:
            showNothingToRestore = true
        case .failed(let reason):
            // Not the alert above: the App Store was not reached, so nothing is
            // known about what this account owns.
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
