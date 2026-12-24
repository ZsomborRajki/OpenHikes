//
//  CommunityReviewRow.swift
//  OpenHikes
//
//  One submission in the reviewer's queue, of either kind.
//

import SwiftUI

/// A row that opens a submission's review, and cannot while a decision about it
/// is on its way.
///
/// A view of its own, so that the list does not read
/// ``CommunityReviewQueue/isDeciding(_:)`` and a decision runs only the rows.
struct CommunityReviewRow<Label: View>: View {
    let submissionID: String
    let queue: CommunityReviewQueue
    let open: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        let isDeciding = queue.isDeciding(submissionID)
        Button(action: open) {
            HStack(spacing: 12) {
                label
                if isDeciding {
                    ProgressView()
                        // Said by the row's value.
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isDeciding)
        .accessibilityValue(isDeciding ? Text("Sending") : Text(verbatim: ""))
    }
}
