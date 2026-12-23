//
//  CommunitySendFormViews.swift
//  OpenHikes
//
//  What both send forms draw the same way, because the rules are about a send
//  and not about either screen: the credit, the photo count, the terms and the
//  toolbar. The wording under each field, the identifiers and when a send may
//  be pressed stay with the forms.
//

import Foundation
import OpenHikesShared
import SwiftUI

/// The display name a send is published under,
/// ``SettingsKey/communityAuthorName`` on both forms.
///
/// Bounded where it is sent (``TextBound/credit``). It is a display name and
/// not a person's name, and may be blank, which is what settles how
/// `PrivacyInfo.xcprivacy` declares it: a user ID, and not Contact Info.
struct CommunityCreditSection: View {
    @Binding var authorName: String
    /// What this screen says the name will be shown beside.
    let footer: LocalizedStringKey
    let identifier: String
    let phase: CommunitySendPhase

    var body: some View {
        Section {
            TextField("Display name", text: $authorName)
                .accessibilityIdentifier(identifier)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.words)
                #endif
                .disabled(phase.isSending)
        } header: {
            Text("Shared as")
        } footer: {
            Text(footer)
        }
    }
}

/// How many photographs this send would carry.
struct CommunitySendPhotoCountRow: View {
    let count: Int
    let identifier: String

    var body: some View {
        LabeledContent("Photos", value: spoken)
            // One element with an explicit value, because an identifier on a
            // container is pushed down onto every descendant: it would match
            // the caption first, and asking for the row's value would get
            // nothing.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Photos")
            .accessibilityValue(spoken)
            .accessibilityIdentifier(identifier)
    }

    private var spoken: String { count == 0 ? String(localized: "None") : "\(count)" }
}

/// The two toolbar items a send form has, in the states a send puts them in.
///
/// The work before the cancel is handed in, because ``CommunityShareSheet``
/// commits the title and the notes there. `onDisappear` is no commit point: a
/// dismissed sheet's content is not always torn down.
struct CommunitySendToolbar: ToolbarContent {
    let phase: CommunitySendPhase
    let confirmIdentifier: String
    /// Whether the confirmation may be pressed, by the form's own floor.
    let canConfirm: Bool
    /// Whether the confirmation is offered at all. A refusal takes it away.
    let offersConfirmation: Bool
    let beforeCancel: (() -> Void)?
    let confirm: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            DismissButton(role: phase.hasFinished ? .close : .cancel, before: beforeCancel)
                .disabled(phase.isSending)
                .accessibilityIdentifier("community-send-dismiss")
        }
        ToolbarItem(placement: .confirmationAction) {
            if phase.isSending {
                ProgressView()
                    .accessibilityLabel("Sending")
            } else if !phase.hasFinished, offersConfirmation {
                RoleButton(.confirm, title: "Send", action: confirm)
                    .accessibilityIdentifier(confirmIdentifier)
                    .disabled(!canConfirm)
            }
        }
    }
}

/// That a person looks at what is sent before anyone else can see it, the rules
/// it is sent under, and the terms that make sending it an agreement. Stated
/// beside the send button and not behind a checkbox.
struct CommunityTermsSection<Rules: View>: View {
    /// "Every … is checked by a person before anyone else can see it."
    let reviewNotice: Text
    /// "By …, you agree to the Terms & Conditions."
    let agreement: Text
    let termsIdentifier: String
    @ViewBuilder var rules: Rules

    var body: some View {
        Section {
            CommunityFootnoteLabel(
                text: reviewNotice,
                systemImage: "checkmark.shield",
                tint: AnyShapeStyle(.tint)
            )
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                rules
                // A `Link` centers its label in whatever width it is given, so
                // the frame is what lines it up with the paragraphs above.
                Link(destination: MapPurchaseLinks.termsAndConditions) {
                    agreement
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                }
                .accessibilityIdentifier(termsIdentifier)
            }
        }
    }
}
