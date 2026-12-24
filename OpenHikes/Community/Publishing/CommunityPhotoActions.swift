//
//  CommunityPhotoActions.swift
//  OpenHikes
//
//  Report, Block and Take Down, about one photograph and not about a hike.
//
//  A contributed photograph is not the hike author's, so all three name the
//  contribution's records and its contributor. The hike's own menu is
//  untouched.
//
//  A view of its own, so that what the menu needs is not on every page
//  ``CommunityPhotoViewer`` draws.
//
//  **A block or a takedown goes back to the trail, and going back fetches
//  nothing.** The trail's detail was downloaded when it opened, so
//  ``CommunityHikeView`` filters what it draws against the block list and
//  ``CommunityReviewQueue/takenDownContributions``, or the pictures would still
//  be in its strip.
//

import OpenHikesShared
import SwiftUI

/// The menu a contributed photograph carries, and the sheets behind it.
struct CommunityPhotoActions: View {
    /// Who contributed the photograph on screen.
    let contribution: CommunityPhotoAttribution
    /// The hike it was contributed to, which the report names as context.
    let listing: CommunityListing
    /// The hiker's own block list.
    let blockList: CommunityBlockList
    /// Needed only by the takedown.
    let transport: any CommunityTransporting
    /// Whether this account may take a contribution down, and where a takedown
    /// is recorded. The server decides, so forging it buys nothing.
    var review: CommunityReviewQueue?
    /// Whether a takedown is out. The gallery's, which stays on the photograph
    /// until it is answered.
    @Binding var isTakingDown: Bool
    /// Leaves the gallery, because what it shows has just been hidden or
    /// removed.
    let onLeave: () -> Void

    @State private var isReporting = false
    @State private var isConfirmingBlock = false
    @State private var isConfirmingTakeDown = false
    @State private var takeDownFailure: CommunityFailure?
    /// What was left over when a take-down unlisted the photographs and could
    /// not delete the submission behind them. Apart from ``takeDownFailure``,
    /// which says that nothing was removed.
    @State private var unlistedCleanupFailure: CommunityFailure?

    var body: some View {
        Menu {
            Button {
                isReporting = true
            } label: {
                Label("Report Photo", systemImage: "exclamationmark.bubble")
            }
            .accessibilityIdentifier("community-photo-report")

            Button(role: .destructive) {
                isConfirmingBlock = true
            } label: {
                Label(blockTitle, systemImage: "hand.raised")
            }
            .accessibilityIdentifier("community-photo-block")

            if review?.isReviewer ?? false {
                Button(role: .destructive) {
                    isConfirmingTakeDown = true
                } label: {
                    Label("Take These Photos Down", systemImage: "trash")
                }
                .accessibilityIdentifier("community-photo-take-down")
            }
        } label: {
            if isTakingDown {
                ProgressView()
            } else {
                Image(systemName: "ellipsis.circle")
            }
        }
        .disabled(isTakingDown)
        .accessibilityLabel("Photo actions")
        .accessibilityIdentifier("community-photo-actions")
        .sheet(isPresented: $isReporting) {
            CommunityReportSheet(listing: listing, contribution: contribution)
        }
        // Out here, because a `.confirmationDialog` attached inside a `Menu`
        // goes with the menu, which is as soon as its item is tapped.
        .confirmationDialog(
            blockPrompt,
            isPresented: $isConfirmingBlock,
            titleVisibility: .visible
        ) {
            Button("Block", role: .destructive) { block() }
                .accessibilityIdentifier("community-photo-block-confirm")
            Button("Cancel", role: .cancel) { /* the dialog closing is the whole action */ }
        } message: {
            Text("""
            Their photos stop appearing on any hike, on this device. You can undo \
            this in Settings. Blocking doesn’t report them or take anything down.
            """)
        }
        .confirmationDialog(
            "Take these photos down?",
            isPresented: $isConfirmingTakeDown,
            titleVisibility: .visible
        ) {
            Button("Take Down", role: .destructive) { takeDown() }
                .accessibilityIdentifier("community-photo-take-down-confirm")
            Button("Cancel", role: .cancel) { /* the dialog closing is the whole action */ }
        } message: {
            Text("""
            They’re removed for everybody and deleted for good. The hike itself \
            isn’t touched.
            """)
        }
        .communityFailureAlert("Couldn’t take them down", failure: $takeDownFailure)
        .unlistedCleanupAlert(failure: $unlistedCleanupFailure) { failure in
            // This menu is the only way back to the submission: once the
            // photographs are unlisted, a reopened gallery has no page for
            // them.
            Text("""
            The photos are off the hike for everybody, but the copy stored with their \
            submission couldn’t be deleted. \(failure.recoverySuggestion ?? failure.localizedDescription) \
            To finish, take them down again before leaving this photo — once you leave, \
            the app can’t reach that copy.
            """)
        }
    }
}

// MARK: - What the menu says

private extension CommunityPhotoActions {
    /// "Block Anna", or "Block This Hiker" when they contributed without a
    /// name. The name is only a credit: the block is keyed on
    /// ``CommunityPhotoAttribution/authorID``.
    var blockTitle: String {
        contribution.credit.map { String(localized: "Block \($0)") }
            ?? String(localized: "Block This Hiker")
    }

    var blockPrompt: String {
        contribution.credit.map { String(localized: "Block \($0)?") }
            ?? String(localized: "Block this hiker?")
    }
}

// MARK: - Doing it

private extension CommunityPhotoActions {
    /// Hides this contributor, then leaves the gallery, the one screen still
    /// showing them.
    func block() {
        blockList.block(contribution.authorID, name: contribution.credit)
        onLeave()
    }

    /// Deletes the contribution and its submission, then leaves, unless the
    /// second delete failed.
    ///
    /// The server refuses it to anybody but a reviewer. A throw means that
    /// nothing was removed, so the screen stays and says so. After
    /// ``CommunityTakedownOutcome/unlisted(cleanupFailure:)`` the photographs
    /// are off the hike for everybody and the submission is still there. The
    /// screen stays for that too, because its menu is the only way to ask
    /// again, and a second try goes straight to the part that failed.
    func takeDown() {
        // The item is drawn only for a reviewer, who always has a queue.
        guard let review else { return }
        isTakingDown = true
        Task {
            let outcome: CommunityTakedownOutcome
            do {
                outcome = try await review.takeDown(contribution, through: transport)
            } catch {
                isTakingDown = false
                takeDownFailure = CommunityFailure(error)
                HapticMoment.outcomeFailed.play()
                return
            }
            isTakingDown = false
            switch outcome {
            case .complete:
                // Here, because success is this screen going away.
                HapticMoment.outcomeSucceeded.play()
                onLeave()
            case .unlisted(let cleanupFailure):
                unlistedCleanupFailure = cleanupFailure
                HapticMoment.outcomeFailed.play()
            }
        }
    }
}
