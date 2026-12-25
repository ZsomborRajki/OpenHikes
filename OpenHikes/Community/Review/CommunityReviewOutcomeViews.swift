//
//  CommunityReviewOutcomeViews.swift
//  OpenHikes
//
//  The two places a ``CommunityReviewOutcome`` is said: over the screen about
//  its submission while there is one, and in the *Community* list. *OK* in
//  either is enough for both.
//

import SwiftUI

extension View {
    /// Says what has come of a decision or a takedown about `submissionID`,
    /// whichever visit to this screen asked for it.
    func communityReviewOutcomeAlert(
        in queue: CommunityReviewQueue?,
        about submissionID: String?
    ) -> some View {
        modifier(CommunityReviewOutcomeAlert(queue: queue, submissionID: submissionID))
    }
}

/// A modifier of its own, so that the screen under it does not read
/// ``CommunityReviewQueue/outcomes``.
private struct CommunityReviewOutcomeAlert: ViewModifier {
    let queue: CommunityReviewQueue?
    let submissionID: String?

    private var unread: Binding<CommunityReviewOutcome?> {
        Binding {
            submissionID.flatMap { queue?.unreadOutcome(about: $0) }
        } set: { outcome in
            if outcome == nil, let submissionID { queue?.markOutcomeRead(about: submissionID) }
        }
    }

    func body(content: Content) -> some View {
        content.alert(
            unread.wrappedValue?.title ?? "",
            isPresented: unread.isPresent(),
            presenting: unread.wrappedValue
        ) { _ in
            Button("OK", role: .cancel) { /* the alert closing is the whole action */ }
        } message: { outcome in
            Text(outcome.message)
        }
    }
}

/// What the list says over the queue. A view of its own, so that the list's
/// body does not read ``CommunityReviewQueue/outcomes``.
struct CommunityReviewOutcomeSection: View {
    let queue: CommunityReviewQueue

    var body: some View {
        if !queue.outcomes.isEmpty {
            Section {
                ForEach(queue.outcomes) { outcome in
                    CommunityReviewOutcomeRow(outcome: outcome, queue: queue)
                }
            }
        }
    }
}

private struct CommunityReviewOutcomeRow: View {
    let outcome: CommunityReviewOutcome
    let queue: CommunityReviewQueue

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                Text(outcome.kind.reviewTitle(outcome.name))
                Label {
                    Text(outcome.title)
                        .font(.subheadline.weight(.medium))
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Text(outcome.message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("community-review-outcome")
            button
                .glassButtonStyle()
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowSeparator(.hidden)
    }

    /// An unfinished takedown stays until it is finished, so it has no *OK*.
    @ViewBuilder private var button: some View {
        if outcome.isUnfinished {
            let isSending = queue.isDeciding(outcome.submissionID)
            Button(role: .destructive) {
                Task { await queue.finishTakedown(outcome) }
            } label: {
                if isSending {
                    ProgressView()
                } else {
                    Text("Take Down")
                }
            }
            .disabled(isSending)
            .accessibilityIdentifier("community-review-finish-takedown")
        } else {
            Button("OK") { queue.markOutcomeRead(about: outcome.submissionID) }
                .accessibilityIdentifier("community-review-outcome-ok")
        }
    }
}
