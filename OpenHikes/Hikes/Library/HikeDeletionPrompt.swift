//
//  HikeDeletionPrompt.swift
//  OpenHikes
//
//  The wording of the question asked before a hike is deleted. A value, so that
//  a suite can hold what the hiker is told without driving a screen.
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

    /// - Parameter walkCount: The walks attached, which go with the hike.
    /// - Parameter hasSharedLink: Whether a link to it was handed out, which
    ///   the deletion stops.
    /// - Parameter publication: Whether a copy of it was sent to the community.
    init(
        title: String,
        photoCount: Int,
        walkCount: Int,
        hasSharedLink: Bool,
        publication: CommunityPublicationState
    ) {
        self.title = String(localized: "Delete “\(title)”?")
        confirmTitle = String(localized: "Delete Hike")
        message = Self.message(
            photoCount: photoCount,
            walkCount: walkCount,
            hasSharedLink: hasSharedLink,
            publication: publication
        )
    }

    /// Fetches the hike's links, so build it only once the question is asked.
    init(hike: Hike) {
        self.init(
            title: hike.displayTitle,
            photoCount: hike.photos.count,
            walkCount: hike.walks?.count ?? 0,
            hasSharedLink: Self.hasSharedLink(hike),
            publication: CommunityPublicationState(
                submissionID: hike.communitySubmissionID,
                listingID: hike.communityListingID
            )
        )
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
        publication: CommunityPublicationState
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
        // The deletion cannot reach a copy already sent, so nothing here claims
        // that one was withdrawn.
        switch publication {
        case .notShared:
            break
        case .awaitingReview:
            sentences.append(
                String(
                    localized: """
                        The copy you sent to the community stays where it is; \
                        deleting this hike does not withdraw it.
                        """
                )
            )
        case .published:
            sentences.append(
                String(
                    localized: """
                        The published copy stays in the community; \
                        deleting this hike does not take it down.
                        """
                )
            )
        }
        return sentences.joined(separator: " ")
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
