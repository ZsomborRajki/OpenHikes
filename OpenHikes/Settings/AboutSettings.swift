//
//  AboutSettings.swift
//  OpenHikes
//
//  The settings page that links out: which build this is, the privacy policy,
//  the terms, the credit for the heights, and the project the app is built in
//  the open as.
//

import SwiftUI

/// App Review 5.1.1(i) wants the policy linked inside the app. The
/// subscription's screen links it too, but a subscriber has no way back to
/// that screen, so nothing here, and nothing on the row that opens this page,
/// reads the subscription.
struct AboutSettings: View {
    static var title: String { String(localized: "About") }

    var body: some View {
        Form {
            // First, because a bug report wants it and the footer under the
            // project's link asks for "the version above".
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

            // What a hiker agrees to by publishing a hike. Publishing is free,
            // so they may never see the subscription's screen. The share form
            // links them too.
            Link("Terms & Conditions", destination: MapPurchaseLinks.termsAndConditions)
                .accessibilityIdentifier("terms-link")
        }
    }

    /// The heights' credit, in the licensor's words and never translated: see
    /// ``ElevationCredit``.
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
