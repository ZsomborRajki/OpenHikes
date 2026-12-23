//
//  CommunityReportSheet.swift
//  OpenHikes
//
//  The screen a hiker reports somebody else's published hike from: a form, so
//  that the report names what it is about and says what is wrong. Why it is
//  mail is in ``CommunityReport``.
//
//  **What `openURL`'s completion reports is narrower than it looks.**
//  `accepted` says that something opened the `mailto:`. It does not say that a
//  draft was composed, or that the device has a mail account at all: Mail takes
//  the URL without one and offers account setup. A hiker may discard the draft
//  too.
//
//  So the screen says that the report was *opened in* the mail app, and both
//  outcomes keep the message copyable and the form within reach, because the
//  app cannot tell them apart.
//

import Foundation
import SwiftUI

struct CommunityReportSheet: View {
    let listing: CommunityListing
    /// The contributed set, when one photograph on the hike is being reported.
    /// `nil` is the ordinary report.
    var contribution: CommunityPhotoAttribution?

    @Environment(\.openURL) private var openURL
    @State private var reason: CommunityReportReason = .objectionable
    @State private var note = ""
    @State private var phase: CommunityMailPhase = .editing

    private var report: CommunityReport {
        CommunityReport(
            listing: listing,
            reason: reason,
            contribution: contribution,
            note: note
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                switch phase {
                case .editing:
                    reportedSection
                    reasonSection
                    noteSection
                    commitmentSection
                case .handedOff, .noMailApp:
                    outcomeSections
                }
            }
            .navigationTitle(contribution == nil ? String(localized: "Report Hike") : String(localized: "Report Photo"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                CommunityMailRequestToolbar(
                    phase: phase,
                    sendIdentifier: "community-report-send",
                    send: { CommunityMailPhase.send(report.mailURL, through: openURL) { phase = $0 } }
                )
            }
        }
    }
}

// MARK: - Filling it in

private extension CommunityReportSheet {
    /// What is being reported, so that a hiker who came from the wrong row
    /// finds out before anything is sent.
    var reportedSection: some View {
        Section {
            if let contribution {
                // The photograph first, because it is what is reported. The
                // hike is where it was found, and the footer says that it is
                // not part of the request.
                LabeledContent(
                    "Photo added by",
                    value: contribution.credit ?? String(localized: "Someone")
                )
                LabeledContent("On", value: listing.title)
            } else {
                LabeledContent("Hike", value: listing.title)
                if !listing.authorName.isEmpty {
                    LabeledContent("Shared by", value: listing.authorName)
                }
            }
        } header: {
            Text("What you’re reporting")
        } footer: {
            if contribution != nil {
                Text("The hike itself isn’t reported — only the photo somebody added to it.")
            }
        }
    }

    var reasonSection: some View {
        Section {
            // Inline: five short choices are quicker to read down than to open.
            Picker("Reason", selection: $reason) {
                ForEach(CommunityReportReason.pickerOrder) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("community-report-reason")
        } header: {
            Text("What’s wrong")
        }
    }

    var noteSection: some View {
        Section {
            TextField("Optional", text: $note, axis: .vertical)
                .lineLimit(3...6)
                .accessibilityIdentifier("community-report-note")
        } header: {
            Text("Anything else")
        } footer: {
            Text("Anything that helps decide quickly — which photo, which part of the route.")
        }
    }

    var commitmentSection: some View {
        Section {
            CommunityFootnoteLabel(
                text: Text("Reports are read and acted on within 24 hours."),
                systemImage: "clock.badge.checkmark",
                tint: AnyShapeStyle(.tint)
            )
        } footer: {
            // The mail app opening is surprising if nobody warned them.
            Text("""
            Your report opens in your mail app so you can send it. \
            You don’t need an account to report a hike.
            """)
        }
    }
}

// MARK: - After the handoff

private extension CommunityReportSheet {
    var outcomeSections: some View {
        CommunityMailOutcomeSections(
            phase: phase,
            noun: String(localized: "Report"),
            handoffDetail: Text("The report reaches the reviewer only once you send it there."),
            plainText: report.plainText,
            identifiers: .init(
                handedOff: "community-report-handed-off",
                noMailApp: "community-report-no-mail-app",
                fallbackText: "community-report-fallback-text",
                copy: "community-report-copy",
                editAgain: "community-report-edit-again"
            ),
            editAgain: { phase = .editing }
        )
    }
}
