//
//  HikeDeletionPrompt.swift
//  OpenHikes
//
//  The wording of the question asked before a hike is deleted.
//

import Foundation
import OpenHikesData
import SwiftData

struct HikeDeletionPrompt: Equatable {
    /// Names the hike, because a swipe on the wrong row is the mistake this is
    /// here to catch.
    let title: String
    /// What goes, in the order of what cannot come back.
    let message: String
    let confirmTitle: String
    /// What can be asked for first, a button each: the hike's own copy taken
    /// down, then the photographs it sent.
    let removalRequests: [CommunityWithdrawal]

    /// - Parameter walkCount: The walks attached, which go with the hike.
    /// - Parameter hasSharedLink: Whether a link to it was handed out, which
    ///   the deletion stops.
    /// - Parameter publication: Whether a copy of it was sent to the community.
    /// - Parameter contribution: Whether its photographs were, to any trail.
    init(
        title: String,
        photoCount: Int,
        walkCount: Int,
        hasSharedLink: Bool,
        publication: CommunityUploadState,
        contribution: CommunityUploadState,
        removalRequests: [CommunityWithdrawal]
    ) {
        self.title = String(localized: "Delete “\(title)”?")
        confirmTitle = String(localized: "Delete Hike")
        self.removalRequests = removalRequests
        message = Self.message(
            photoCount: photoCount,
            walkCount: walkCount,
            hasSharedLink: hasSharedLink,
            publication: publication,
            contribution: contribution
        )
    }

    /// Fetches the hike's links, so build it only once the question is asked.
    init(hike: Hike) {
        let ownCopy = CommunityWithdrawal(hike: hike)
        let photographs = CommunityWithdrawal(contributedPhotosOf: hike)
        self.init(
            title: hike.displayTitle,
            photoCount: hike.photos.count,
            walkCount: hike.walks?.count ?? 0,
            hasSharedLink: Self.hasSharedLink(hike),
            publication: Self.state(of: .route, on: hike, request: ownCopy),
            contribution: Self.state(of: .photos, on: hike, request: photographs),
            removalRequests: [ownCopy, photographs].compactMap(\.self)
        )
    }

    /// An unfinished upload may be up there before any column names it, and then
    /// only `request` does.
    private static func state(
        of kind: CommunityUploadKind,
        on hike: Hike,
        request: CommunityWithdrawal?
    ) -> CommunityUploadState {
        let state = kind.state(of: hike)
        return state == .notShared && request != nil ? .awaitingReview : state
    }

    /// A link not yet confirmed was never handed out, so it is not one the
    /// hiker is about to lose.
    private static func hasSharedLink(_ hike: Hike) -> Bool {
        guard let context = hike.modelContext,
              let links = try? HikeShareLink.links(of: hike.id, in: context) else { return false }
        return links.contains(where: \.isConfirmed)
    }

    /// Photographs and walks are named only when there are some. The sentence
    /// on other devices is always there: no care on this device undoes it.
    private static func message(
        photoCount: Int,
        walkCount: Int,
        hasSharedLink: Bool,
        publication: CommunityUploadState,
        contribution: CommunityUploadState
    ) -> String {
        var sentences = [loss(photoCount: photoCount, walkCount: walkCount)]
        sentences.append(
            String(localized: "This also removes it from your other devices.")
        )
        // Worded for one link or several: a hike changed since it was shared is
        // given another.
        if hasSharedLink {
            sentences.append(String(localized: "Any shared link to it stops working."))
        }
        if let staying = staying(publication: publication, contribution: contribution) {
            sentences.append(staying)
        }
        return sentences.joined(separator: " ")
    }

    /// What stays in the community, or `nil` for a hike that sent nothing there.
    /// The deletion cannot reach it, so nothing here claims that any of it was
    /// withdrawn.
    ///
    /// The photographs may still be waiting for review, so no sentence says that
    /// a trail shows them. A hike that sent both is told in one sentence, because
    /// the question is long already.
    private static func staying(
        publication: CommunityUploadState,
        contribution: CommunityUploadState
    ) -> String? {
        switch (publication, contribution != .notShared) {
        case (.notShared, false):
            nil
        case (.notShared, true):
            String(
                localized: """
                    The photos you sent to the community stay where they are; \
                    deleting this hike does not remove them.
                    """
            )
        case (.awaitingReview, false):
            String(
                localized: """
                    The copy you sent to the community stays where it is; \
                    deleting this hike does not withdraw it.
                    """
            )
        case (.published, false):
            String(
                localized: """
                    The published copy stays in the community; \
                    deleting this hike does not take it down.
                    """
            )
        case (.awaitingReview, true), (.published, true):
            String(
                localized: """
                    The copy and the photos you sent to the community stay where \
                    they are; deleting this hike does not remove them.
                    """
            )
        }
    }

    /// What is gone for good. Photographs come before walks, because their
    /// pixels have no second copy anywhere.
    ///
    /// Four whole sentences, never one assembled from clauses, so that a
    /// translator can move its parts.
    private static func loss(photoCount: Int, walkCount: Int) -> String {
        switch (photoCount > 0, walkCount > 0) {
        case (false, false):
            String(localized: "Its route and statistics are deleted for good.")
        case (true, false):
            String(
                localized: """
                    Its route, statistics and \(photographs(photoCount)) \
                    are deleted for good.
                    """
            )
        case (false, true):
            String(
                localized: """
                    Its route, statistics and \(walks(walkCount)) \
                    are deleted for good.
                    """
            )
        case (true, true):
            String(
                localized: """
                    Its route, statistics, \(photographs(photoCount)) \
                    and \(walks(walkCount)) are deleted for good.
                    """
            )
        }
    }

    /// A plural variation in the catalog, which says "1 photograph".
    private static func photographs(_ count: Int) -> String {
        String(localized: "\(count) photographs")
    }

    /// A plural variation in the catalog, which says "1 activity".
    private static func walks(_ count: Int) -> String {
        String(localized: "\(count) activities")
    }
}
