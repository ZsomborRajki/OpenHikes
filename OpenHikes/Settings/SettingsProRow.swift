//
//  SettingsProRow.swift
//  OpenHikes
//
//  *OpenHikes Pro* on the settings menu: the way to the paywall for a hiker
//  who has not subscribed, and the way to the App Store's subscription sheet
//  for one who has. One row in one place, whoever is looking. It used to be
//  a *Subscription* section near the top for a subscriber and a row at the
//  foot of *About* for everybody else.
//
//  **The row is drawn whatever the store says.** `MapPaywallView` had exactly
//  one other entry point in the whole app — a locked card on *Map Modes* —
//  and that card is disabled whenever `Secrets.canLoadTiles` is false, which
//  is every build without the gitignored `OpenHikes/Secrets.plist`. A Release
//  archive cut without that file therefore shipped an app in which OpenHikes
//  Pro could not be bought at all, and in which **Restore Purchases**, which
//  lives on the same screen, was equally out of reach: an existing subscriber
//  reinstalling starts un-entitled, and their route back was the row that
//  build disables.
//
//  App Review has to be able to find and buy a listed in-app purchase. A
//  subscription in App Store Connect with no reachable buy screen is the
//  shape of a 2.1 rejection, and the key that decided it lives on one
//  laptop. So this row reads no product and no key, and the entitlement only
//  to choose which of its two sheets to open.
//  `Scripts/check-release-secrets.sh` covers the other half — a keyless
//  archive can sell the subscription, but still cannot draw the styles it
//  sells.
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
        // way round: the cost of showing it to somebody who turns out to be
        // subscribed is a sheet that closes itself, and the cost of hiding
        // it is the dead end this row is here to remove.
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
