//
//  SettingsProRow.swift
//  OpenHikes
//
//  *OpenHikes Pro* on the settings menu: the paywall for a hiker who has not
//  subscribed, and the App Store's subscription sheet for one who has.
//
//  Drawn whatever the store says and whatever keys the build has, because App
//  Review has to be able to find the purchase, and *Restore Purchases* is on
//  the paywall. So this row reads no product and no key, and the entitlement
//  only to choose which of the two sheets to open.
//

import StoreKit
import SwiftUI

struct SettingsProRow: View {
    let entitlement: MapEntitlementStore
    /// Opens the paywall, which ``SettingsView`` presents: the sheet belongs
    /// to the screen, not to a row of it.
    let showPaywall: () -> Void

    @State private var showManageSubscription = false

    var body: some View {
        // `isEntitled` is false while StoreKit is still answering, so the
        // paywall's row is what is drawn in that window. That is the right
        // way round: for somebody who turns out to be subscribed, the paywall
        // closes itself.
        if entitlement.isEntitled {
            manageSubscriptionRow
        } else {
            Button(action: showPaywall) {
                label(value: nil)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings-pro-row")
            .accessibilityHint("Opens the subscription screen, where purchases can also be restored.")
        }
    }

    /// The way out, shown to a subscriber.
    ///
    /// Apple already offers this in the system Settings app, but a
    /// subscription the app will not help you leave is both a support burden
    /// and a bad-faith one. `manageSubscriptionsSheet` opens the App Store's
    /// own sheet, so nothing here can misreport what is actually being billed.
    private var manageSubscriptionRow: some View {
        Button {
            showManageSubscription = true
        } label: {
            label(value: String(localized: "Subscribed"))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("manage-subscription-row")
        .accessibilityHint("Opens the App Store subscription settings.")
        #if os(iOS)
        .manageSubscriptionsSheet(isPresented: $showManageSubscription)
        #endif
    }

    /// The row as the pages' rows beside it are drawn, chevron included,
    /// though it opens a sheet: on a menu, one row in the accent color reads
    /// as a different kind of thing, and it is the same kind.
    private func label(value: String?) -> some View {
        HStack {
            Label {
                Text("OpenHikes Pro")
                    .foregroundStyle(.primary)
            } icon: {
                Image(systemName: "map.circle")
                    .foregroundStyle(.tint)
            }
            Spacer()
            if let value {
                Text(value)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                // In from the row's edge by what the list's own chevrons
                // are, measured against the rows above and below it: without
                // it this one stands two points to their right.
                .padding(.trailing, 2)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
