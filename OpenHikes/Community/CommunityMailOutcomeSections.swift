//
//  CommunityMailOutcomeSections.swift
//  OpenHikes
//
//  What a sheet shows after it has handed a message to the mail app, or found
//  that nothing would take it, and the toolbar of such a sheet. For
//  ``CommunityReportSheet`` and ``CommunityWithdrawalSheet``.
//
//  The sentence that names the message is passed whole, because English writes
//  the noun in lower case there and German must not. The identifiers are passed
//  one by one, so that a search for the string a UI test uses finds it.
//

import OpenHikesShared
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// What became of the handoff. Both answers leave the hiker holding the
/// message.
struct CommunityMailOutcomeSections: View {
    struct Identifiers {
        let handedOff: String
        let noMailApp: String
        let fallbackText: String
        let copy: String
        let editAgain: String
    }

    /// Either outcome. A sheet still ``CommunityMailPhase/editing`` shows its
    /// form instead.
    let phase: CommunityMailPhase
    /// What this sheet calls the thing it is sending, capitalized: "Report",
    /// "Request". Used on two buttons.
    let noun: String
    /// The line under a handoff, which names the thing sent in a sentence.
    let handoffDetail: Text
    let plainText: String
    let identifiers: Identifiers
    /// Back to the form, with what the hiker typed still in it.
    let editAgain: () -> Void

    var body: some View {
        switch phase {
        case .editing: EmptyView()
        case .handedOff: handedOffSection
        case .noMailApp: noMailAppSection
        }
        messageSection
        editAgainSection
    }

    private var handedOffSection: some View {
        CommunityOutcomeSection(
            symbol: "envelope",
            tint: AnyShapeStyle(.tint),
            headline: Text("Opened in your mail app"),
            detail: handoffDetail,
            identifier: identifiers.handedOff,
            moment: .outcomeSucceeded
        )
    }

    private var noMailAppSection: some View {
        CommunityOutcomeSection(
            symbol: "envelope.badge.shield.half.filled",
            tint: AnyShapeStyle(.secondary),
            headline: Text("No mail app answered"),
            detail: Text("Nothing on this device offered to write the message."),
            identifier: identifiers.noMailApp,
            // Nothing would write the message, so it has not gone anywhere.
            moment: .outcomeFailed
        )
    }

    /// The message itself, kept within reach after *either* outcome, because a
    /// mail app that opened may not have composed anything
    /// (``CommunityReportSheet``).
    private var messageSection: some View {
        Section {
            Text(plainText)
                .font(.footnote.monospaced())
                .textSelection(.enabled)
                .accessibilityIdentifier(identifiers.fallbackText)
            #if canImport(UIKit)
            Button {
                UIPasteboard.general.string = plainText
            } label: {
                Label("Copy \(noun)", systemImage: "doc.on.doc")
            }
            .accessibilityIdentifier(identifiers.copy)
            #endif
        } header: {
            Text("Send this to \(CommunityReport.recipient)")
        } footer: {
            Text("""
            If no message opened — no mail account set up, or you closed the \
            draft — copy this and send it yourself.
            """)
        }
    }

    /// The way back to the form, with what the hiker typed still in it.
    private var editAgainSection: some View {
        Section {
            Button("Back to the \(noun)", action: editAgain)
                .accessibilityIdentifier(identifiers.editAgain)
        }
    }
}

/// Cancel or Done on one side, Send on the other, for a sheet that mails the
/// reviewer.
///
/// ``DismissButton``, because an `@Environment(\.dismiss)` on the sheet would
/// rebuild its whole form on every scene-phase change, and the mail handoff is
/// one.
struct CommunityMailRequestToolbar: ToolbarContent {
    let phase: CommunityMailPhase
    let sendIdentifier: String
    let send: () -> Void

    @ToolbarContentBuilder var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            DismissButton(role: phase == .editing ? .cancel : .close)
        }
        ToolbarItem(placement: .confirmationAction) {
            if phase == .editing {
                RoleButton(.confirm, title: "Send", action: send)
                    .accessibilityIdentifier(sendIdentifier)
            }
        }
    }
}
