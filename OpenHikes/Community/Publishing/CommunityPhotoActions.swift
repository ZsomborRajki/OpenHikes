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

import SwiftUI

/// The menu a contributed photograph carries, and the sheets behind it.
struct CommunityPhotoActions: View {
    /// Who contributed the photograph on screen.
    let contribution: CommunityPhotoAttribution
    /// The hike it was contributed to, which the report names as context.
    let listing: CommunityListing
    /// The hiker's own block list.
    let blockList: CommunityBlockList
    /// Whether this account may take a contribution down, and what takes it
    /// down. The server decides, so forging it buys nothing.
    let review: CommunityReviewQueue
    /// Whether a takedown is out. The gallery's, which stays on the photograph
    /// until it is answered.
    @Binding var isTakingDown: Bool
    /// The gallery the photograph is in, left once it is hidden or removed.
    let gallery: PhotoGallery?
    /// Every photograph of this contribution's in the gallery, which go
    /// together.
    let photographs: Set<PhotoGallerySource>

    @State private var isReporting = false
    @State private var isConfirmingBlock = false
    @State private var isConfirmingTakeDown = false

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

            if review.isReviewer {
                Button(role: .destructive) {
                    isConfirmingTakeDown = true
                } label: {
                    Label("Take These Photos Down", systemImage: "trash")
                }
                .disabled(review.isDeciding(contribution.photoSubmissionID))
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
        .communityReviewOutcomeAlert(in: review, about: contribution.photoSubmissionID)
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

/// Not private, so that a suite can take photographs down as the button does.
extension CommunityPhotoActions {
    /// Hides this contributor, then leaves the gallery, the one screen still
    /// showing them.
    private func block() {
        blockList.block(contribution.authorID, name: contribution.credit)
        gallery?.close(.withItsPhotograph)
    }

    /// Deletes the contribution and its submission, then leaves the gallery
    /// where it is on one of these photographs: the reviewer may have closed
    /// it, and be looking at another hike's.
    ///
    /// The server refuses it to anybody but a reviewer. What failed is
    /// ``CommunityReviewQueue/outcomes``' to say, and the gallery stays for it,
    /// because its menu can ask again.
    func takeDown() {
        isTakingDown = true
        Task {
            let outcome = await review.takeDown(contribution)
            isTakingDown = false
            guard outcome == .complete, let page = gallery?.page, photographs.contains(page) else { return }
            gallery?.close(.withItsPhotograph)
        }
    }
}
