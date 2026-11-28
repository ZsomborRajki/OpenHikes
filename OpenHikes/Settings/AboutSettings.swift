//
//  AboutSettings.swift
//  OpenHikes
//
//  The settings page that links out: which build this is, the privacy policy,
//  the terms, the credit for the heights, and the project the app is built in
//  the open as.
//
//  There is no live state here and nothing that could rebuild
//  ``SettingsView``. It is a page of its own because the policy link is a
//  submission requirement rather than a setting, and the reasoning for where
//  it lives belongs beside it: the same argument ``MapPurchaseLinks`` makes
//  for keeping those URLs out of a view body.
//

import SwiftUI

/// The build, the privacy policy, the terms, the credit and the project — on
/// a page the menu links unconditionally.
///
/// App Review 5.1.1(i) wants the policy linked *inside* the app as well as
/// in App Store Connect, and until its row existed the only link to it was
/// the purchase disclosure on ``MapPaywallView`` — the one screen that
/// cannot be relied on to be reachable. It dismisses itself once the store
/// reports the subscription, so a subscriber has no route back to it; the
/// map cards that open it are disabled outright in a build whose paid
/// sources have no API key; and while StoreKit is still answering, a paid
/// card is disabled too. The policy has to survive all three, so nothing
/// here, and nothing on the row that opens this page, reads an entitlement,
/// a product or a key. The disclosure link stays where it is as well:
/// 3.1.2(a) wants it on the screen that takes the money, and this is not
/// that screen.
///
/// It is the same ``MapPurchaseLinks/privacyPolicy`` the paywall links, so
/// the two cannot drift and the assertion that it resolves covers both.
struct AboutSettings: View {
    static var title: String { String(localized: "About") }

    var body: some View {
        Form {
            // First, because it is the first thing a bug report wants and the
            // footer under the project's link asks for "the version above".
            //
            // It is worth a row because #340 made a version map to a commit:
            // an archived build is tagged `v<marketing>-<build>`, which is
            // only useful to somebody who can read those two numbers off a
            // device.
            Section {
                LabeledContent("Version", value: AppVersion.display)
                    .accessibilityIdentifier("app-version-row")
            }
            legalSection
            elevationSection
            projectSection
        }
        .navigationTitle(Self.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var legalSection: some View {
        Section {
            Link("Privacy Policy", destination: MapPurchaseLinks.privacyPolicy)
                .accessibilityIdentifier("privacy-policy-link")

            // Beside the policy rather than behind the paywall, and for a
            // different reason than 5.1.1(i). These terms are what a hiker
            // agrees to by publishing a hike — what they may share, the
            // licence they grant, and how to have something taken down — and
            // publishing is free, so a hiker bound by them may never see the
            // one screen that links Apple's EULA. The share form links them
            // too, at the moment they matter; this is where somebody goes
            // looking for them afterwards.
            Link("Terms & Conditions", destination: MapPurchaseLinks.termsAndConditions)
                .accessibilityIdentifier("terms-link")
        }
    }

    /// The heights' credit, in the licensor's words: the licence of the
    /// Copernicus DEM asks for it wherever its data is shown, and a profile
    /// drawn from it is. Not translated — see ``ElevationCredit``.
    ///
    /// The words are the footer under the link. They were a caption inside
    /// its row, five lines of small print in the middle of a list.
    private var elevationSection: some View {
        Section {
            Link("Elevation Data", destination: ElevationCredit.productPage)
                .accessibilityIdentifier("elevation-credit-link")
        } footer: {
            Text(verbatim: ElevationCredit.notice)
                .accessibilityIdentifier("elevation-credit-notice")
        }
    }

    private var projectSection: some View {
        Section {
            Link(destination: URL(string: "https://github.com/ZsomborRajki/OpenHikes")!) {
                Text("Project on GitHub")
            }
            .accessibilityIdentifier("project-github-link")
        } footer: {
            Text("Share feedback or report an issue on GitHub. Please include the version above.")
        }
    }
}
