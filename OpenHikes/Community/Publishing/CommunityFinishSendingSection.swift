//
//  CommunityFinishSendingSection.swift
//  OpenHikes
//
//  What a send form shows for an upload that the review queue has not been told
//  about, or that nobody knows the end of (`CommunityQueueing.swift`). Its words
//  are true of both. It offers the one thing that is left, which uploads nothing
//  (``CommunityUploadQueueing/finish(_:hike:transport:now:save:)``).
//

import OpenHikesShared
import SwiftUI

/// The sections a form is replaced by while its upload is unfinished.
struct CommunityFinishSendingSection: View {
    /// The three leaves' identifiers, which each form names for itself.
    struct Identifiers {
        let outcome: String
        let failure: String
        let button: String
    }

    /// Where the form is. One value and not two flags, so that a retry and its
    /// failure are one view, and the button does not move.
    let phase: CommunitySendPhase
    /// What was being sent and what finishing does, in this form's own words.
    let detail: LocalizedStringKey
    let identifiers: Identifiers
    let finish: () -> Void

    /// Why the last attempt to finish did not, when this launch made one. Gone
    /// while a retry is in flight.
    private var failure: CommunityFailure? {
        guard case .awaitingQueue(let failure) = phase else { return nil }
        return failure
    }

    var body: some View {
        CommunityOutcomeSection(
            symbol: "exclamationmark.icloud",
            tint: AnyShapeStyle(.orange),
            headline: Text("Not yet sent for review"),
            detail: Text(detail),
            identifier: identifiers.outcome,
            // A form opened on an upload that an earlier launch left behind has
            // nothing to announce.
            moment: failure == nil ? nil : HapticMoment.outcomeFailed
        )
        if let failure {
            CommunityFailureNotice(failure: failure, identifier: identifiers.failure)
        }
        Section {
            Button("Finish Sending", systemImage: "paperplane", action: finish)
                .disabled(phase.isSending)
                .accessibilityIdentifier(identifiers.button)
        }
        // The outcome section knocks once, when it first appears, and a retry
        // never takes it off. So a retry that fails is announced here.
        .sensoryFeedback(trigger: phase) { old, new in
            guard old == .finishing, case .awaitingQueue(.some) = new else { return nil }
            return HapticMoment.outcomeFailed.feedback
        }
    }
}
