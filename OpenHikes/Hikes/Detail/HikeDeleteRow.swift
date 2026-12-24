//
//  HikeDeleteRow.swift
//  OpenHikes
//
//  *Delete Hike*, at the foot of a saved hike's screen, by the owner's
//  decision. It asks what the swipe on the hike's row asks
//  (``HikeDeletionPrompt``), and the deletion is the list's own: see
//  `MapSheet`'s `delete(_:among:)`.
//

import OpenHikesData
import SwiftUI

struct HikeDeleteRow: View {
    let hike: Hike
    /// Deletes the hike, once the hiker has said yes.
    let onDelete: (Hike) -> Void
    /// Opens a removal request the question offers, and keeps the hike.
    let onWithdraw: (CommunityWithdrawal) -> Void

    @State private var isConfirming = false
    /// Built at the tap, because the words count the hike's photographs and
    /// walks: a body that read those would run again on every one added. Kept
    /// after the question closes, so the dialog is not blank as it animates
    /// away.
    @State private var prompt: HikeDeletionPrompt?

    var body: some View {
        PlaceCardList {
            Button(role: .destructive) {
                prompt = HikeDeletionPrompt(hike: hike)
                isConfirming = true
            } label: {
                Label(String(localized: "Delete Hike"), systemImage: "trash")
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, minHeight: StatCardMetrics.rowMinimumHeight, alignment: .leading)
                    // The whole row is the target — see ``StatRow``.
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hike-delete")
        }
        .confirmationDialog(
            prompt?.title ?? "",
            isPresented: $isConfirming,
            titleVisibility: .visible
        ) {
            Button(prompt?.confirmTitle ?? "", role: .destructive) { onDelete(hike) }
            // Above Cancel, as in the list's question.
            ForEach(prompt?.removalRequests ?? []) { request in
                Button(request.askFirstTitle) { onWithdraw(request.current(on: hike)) }
            }
            Button("Cancel", role: .cancel) { /* intentionally empty */ }
        } message: {
            Text(prompt?.message ?? "")
        }
    }
}
