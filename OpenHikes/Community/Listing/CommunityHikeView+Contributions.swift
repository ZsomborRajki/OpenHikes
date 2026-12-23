//
//  CommunityHikeView+Contributions.swift
//  OpenHikes
//
//  What other hikers have added to this trail: a second fetch, and what of it
//  this hiker may see. The request leaves out everybody already blocked, and
//  ``visible(_:)`` leaves out what is hidden while the screen is up.
//

import os
import SwiftUI

extension CommunityHikeView {
    /// Where a failed contribution or Commons fetch goes instead of onto the
    /// screen.
    static var fetchLogger: Logger {
        Logger(subsystem: "OpenHikes", category: "Community")
    }

    /// Asks what other hikers have added to this trail, and hangs it on the
    /// detail already on screen.
    ///
    /// **A failure is silent.** The hiker did not ask for this, and can do
    /// nothing about it.
    ///
    /// **Blocked contributors go into the request**, because downloading a
    /// stranger's pictures is already the cost a block is meant to spare.
    func loadContributions() {
        session.contributionsTask = Task {
            let contributions: [CommunityPhotoContribution]
            do {
                contributions = try await transport.contributedPhotos(
                    for: listing.id,
                    excluding: blockList.blockedIDs,
                    downloadingInto: session.downloadDirectory
                )
            } catch {
                Self.fetchLogger.debug(
                    """
                    Could not load contributed photos: \
                    \(error.localizedDescription, privacy: .public)
                    """
                )
                return
            }
            guard !Task.isCancelled, !contributions.isEmpty else { return }
            // The detail on screen *now*: a curated route's Commons photographs
            // and heights may have landed on it.
            guard case .loaded(var detail) = session.phase else { return }
            detail.contributions = contributions
            withAnimation { session.phase = .loaded(detail) }
            // The whole merged set and not only the new ones, so that the strip
            // and the pins are one answer.
            publishPhotoPins(visible(detail))
        }
    }

    /// `detail` without the contributed sets this hiker may no longer see: a
    /// contributor blocked, or a set taken down by a reviewer, while the screen
    /// was up. Neither can reach a request that is long finished, and nothing
    /// is fetched again when the gallery closes.
    ///
    /// ``CommunityPreviewSession/phase`` keeps every set, so unblocking brings
    /// the photographs back without a download.
    func visible(_ detail: CommunityHikeDetail) -> CommunityHikeDetail {
        detail.visible(to: blockList, review: review)
    }

    /// Hands the map where this hike's photographs were taken, and what a tap
    /// on one of those pins opens. Always the detail the strip is drawing.
    func publishPhotoPins(_ detail: CommunityHikeDetail) {
        browser.previewPhotosLoaded(detail.previewPhotos, of: listing) { file in
            openPhoto(file)
        }
    }

    /// Hands the map the photographs this hiker may see now, after a block or a
    /// takedown. None is an answer too: it takes the pins down.
    func republishPhotoPins() {
        guard case .loaded(let detail) = session.phase else { return }
        publishPhotoPins(visible(detail))
    }

    /// Opens the gallery at the photograph in `file`, over the photographs the
    /// strip shows *now*. By file, because photographs still landing move the
    /// others along.
    func openPhoto(_ file: URL) {
        guard case .loaded(let current) = session.phase else { return }
        let photos = visible(current).galleryPhotos
        guard let photo = photos.first(where: { $0.fileURL == file }) else { return }
        onOpenPhoto(photos, photo.index)
    }
}

extension CommunityHikeDetail {
    /// This detail without the contributed sets of authors they blocked, nor
    /// the ones a reviewer took down. Both the strip and a gallery over it
    /// (``CommunityPhotoViewer/Live``) draw this, so the gallery never pages
    /// through a photograph the strip has hidden.
    @MainActor
    func visible(to blockList: CommunityBlockList, review: CommunityReviewQueue?) -> CommunityHikeDetail {
        excluding(authors: blockList.blockedIDs, contributions: review?.takenDownContributions ?? [])
    }
}
