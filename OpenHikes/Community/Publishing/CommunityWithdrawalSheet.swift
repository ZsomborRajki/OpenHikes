//
//  CommunityWithdrawalSheet.swift
//  OpenHikes
//
//  The screen a hiker asks for their own shared hike, or the photographs they
//  added to a trail, to be taken down from. What it says about either is
//  ``CommunityWithdrawal``'s.
//
//  ``CommunityReportSheet``'s mirror, and deliberately the same screen in the
//  other direction: a form that names what is being asked about, a place to
//  say why, a handoff to the device's mail app, and a copyable fallback that
//  neither outcome can take away. Every argument in that file's header applies
//  here unchanged, including the one that matters most — `openURL`'s `accepted`
//  says something opened the `mailto:`, not that a message exists — so this
//  screen says *opened in* rather than *waiting in* too, and never becomes a
//  dead end.
//
//  ## What this does not claim
//
//  Nothing here says the hike has been taken down, and nothing changes on the
//  hike: the app cannot delete a public record, and a screen that said
//  "Withdrawn" would be a lie told at the one moment a hiker most needs the
//  truth. What it does is compose the message the privacy policy and the terms
//  already ask for, with the two record names a reviewer needs — the names
//  that live only on the `Hike` row and go when it does.
//
//  ## Why the reason is a free-text note and not a picker
//
//  ``CommunityReportSheet`` has a picker because a reviewer judging somebody
//  else's hike needs to know which of five different things to look at. A
//  hiker asking for their own hike back needs no grounds at all — it is their
//  route and their photographs — so there is nothing to pick from, and a
//  picker would read as a bar to clear.
//

import Foundation
import SwiftUI

struct CommunityWithdrawalSheet: View {
    /// Where the sheet is in the trip from form to handoff. Spelled the same
    /// way ``CommunityReportSheet``'s is, and for the same reason.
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
                case .handedOff:
                    outcomeSections(.handedOff)
                case .noMailApp:
                    outcomeSections(.noMailApp)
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
                    send: send
                )
            }
        }
    }
}

// MARK: - Filling it in

private extension CommunityWithdrawalSheet {
    /// Which hike or which hike's photographs, said before anything is sent — the
    /// same first section the report sheet opens with, and for the same
    /// reason: a hiker who reached this from the wrong row should find that
    /// out here.
    var subjectSection: some View {
        Section {
            LabeledContent(withdrawal.titleLabel, value: withdrawal.title)
            LabeledContent("Status", value: withdrawal.statusValue)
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

    /// What happens next, in the words the published pages use.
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
    /// Shared with ``CommunityReportSheet`` — see
    /// ``CommunityMailOutcomeSections``.
    func outcomeSections(_ outcome: CommunityMailOutcome) -> some View {
        CommunityMailOutcomeSections(
            outcome: outcome,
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

// MARK: - Handing it over

private extension CommunityWithdrawalSheet {
    /// Opens the composed mail, or says nothing would — the same two outcomes
    /// ``CommunityReportSheet/send()`` has, including a `mailto:` that could
    /// not be formed landing in the copyable one.
    func send() {
        guard let url = composed.mailURL else {
            phase = .noMailApp
            return
        }
        openURL(url) { accepted in
            phase = accepted ? .handedOff : .noMailApp
        }
    }
}
