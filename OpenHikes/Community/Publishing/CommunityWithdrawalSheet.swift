//
//  CommunityWithdrawalSheet.swift
//  OpenHikes
//
//  The screen a hiker asks for their own shared hike, or the photographs they
//  added to a trail, to be taken down from. The words are
//  ``CommunityWithdrawal``'s. Otherwise it is ``CommunityReportSheet``'s
//  mirror, and that file's header says what a handoff to the mail app does and
//  does not mean.
//
//  **Nothing here says that anything has been taken down**, and nothing changes
//  on the hike, because the app cannot delete a public record.
//
//  There is a note and no picker of reasons: a hiker needs no grounds to ask
//  for their own hike back.
//

import Foundation
import SwiftUI

struct CommunityWithdrawalSheet: View {
    let withdrawal: CommunityWithdrawal

    @Environment(\.openURL) private var openURL
    @State private var note = ""
    @State private var phase: CommunityMailPhase = .editing

    private var composed: CommunityWithdrawal {
        var request = withdrawal
        request.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return request
    }

    var body: some View {
        NavigationStack {
            Form {
                switch phase {
                case .editing:
                    subjectSection
                    noteSection
                    whatHappensSection
                case .handedOff, .noMailApp:
                    outcomeSections
                }
            }
            .navigationTitle(withdrawal.formTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                CommunityMailRequestToolbar(
                    phase: phase,
                    sendIdentifier: "community-withdrawal-send",
                    send: { CommunityMailPhase.send(composed.mailURL, through: openURL) { phase = $0 } }
                )
            }
        }
    }
}

// MARK: - Filling it in

private extension CommunityWithdrawalSheet {
    /// Which hike this is about, so that a hiker who came from the wrong row
    /// finds out before anything is sent.
    var subjectSection: some View {
        Section {
            LabeledContent(withdrawal.titleLabel, value: withdrawal.title)
            if let status = withdrawal.statusValue {
                LabeledContent("Status", value: status)
            }
        } header: {
            Text("What you’re asking about")
        } footer: {
            Text(withdrawal.statusFooter)
        }
    }

    var noteSection: some View {
        Section {
            TextField("Optional", text: $note, axis: .vertical)
                .lineLimit(3...6)
                .accessibilityIdentifier("community-withdrawal-note")
        } header: {
            Text("Anything else")
        } footer: {
            Text(withdrawal.noteFooter)
        }
    }

    var whatHappensSection: some View {
        Section {
            CommunityFootnoteLabel(
                text: Text("Removal requests are read and acted on within 24 hours."),
                systemImage: "clock.badge.checkmark",
                tint: AnyShapeStyle(.tint)
            )
        } footer: {
            Text(withdrawal.handoffFooter)
        }
    }
}

// MARK: - After the handoff

private extension CommunityWithdrawalSheet {
    var outcomeSections: some View {
        CommunityMailOutcomeSections(
            phase: phase,
            noun: String(localized: "Request"),
            handoffDetail: Text("The request reaches the reviewer only once you send it there."),
            plainText: composed.plainText,
            identifiers: .init(
                handedOff: "community-withdrawal-handed-off",
                noMailApp: "community-withdrawal-no-mail-app",
                fallbackText: "community-withdrawal-fallback-text",
                copy: "community-withdrawal-copy",
                editAgain: "community-withdrawal-edit-again"
            ),
            editAgain: { phase = .editing }
        )
    }
}
