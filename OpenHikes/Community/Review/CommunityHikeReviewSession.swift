//
//  CommunityHikeReviewSession.swift
//  OpenHikes
//
//  One review of a queued hike, held where a turn of the phone cannot reach it.
//
//  A turn takes the review out of the sheet and builds it again in the side
//  panel, or the other way round. Kept in the screen's own `@State`, all of
//  this would start over there: the download, the photographs struck off, the
//  corrected title, and a publish or decline under way. ``SheetPresentation``
//  keeps one for each queued hike on the stack and ends it when the route
//  leaves the path (``CommunityReviewDecisions/end()``).
//
//  A contributed-photo review keeps only a ``CommunityReviewDecisions``,
//  because it has no title to correct.
//

import Foundation
import Observation
import OpenHikesData

@Observable
final class CommunityHikeReviewSession: SheetSession {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor (see ``LocationManager``'s deinit).
    nonisolated deinit { /* intentionally empty */ }

    /// What has arrived, what is struck off and the decision under way.
    let decisions: CommunityReviewDecisions<CommunityHikeDetail>
    /// The title as it will be published, which starts as the one that was
    /// sent. Only the *listing's*: the submission keeps what its author wrote.
    var titleDraft: String
    /// Where the submission's places sit along its route, measured once for the
    /// review and off the main actor past ``HikePlaceRows``'s budget.
    let placeRows: HikePlaceRows
    /// Who ``placeRows`` keeps the anchors for.
    private let placeOwner = UUID()

    init(pending: CommunityPendingSubmission, placeRows: HikePlaceRows = HikePlaceRows()) {
        decisions = CommunityReviewDecisions(listing: pending.prospectiveListing)
        titleDraft = pending.title
        self.placeRows = placeRows
    }

    func end() {
        decisions.end()
    }

    /// The title this would be published under, bounded here and not on the
    /// field, so that nothing resists the typing.
    ///
    /// Empty when the field is cleared, and then *Publish* is refused. Falling
    /// back to the submitted title would publish the name a reviewer has just
    /// deleted.
    var publishedTitle: String {
        BoundedText.boundedOrEmpty(titleDraft, to: .title)
    }

    /// Whether publishing `pending` would produce a listing anybody can see.
    ///
    /// - **The author** should always be there, and is checked because nothing
    ///   later would report a listing published without one: it is live and
    ///   invisible to every client.
    /// - **``CommunityReviewDecisions/canDecide``** waits for the download,
    ///   because a queue entry does not know its photographs: published before
    ///   it, a listing would say it has none.
    func canPublish(_ pending: CommunityPendingSubmission) -> Bool {
        decisions.canDecide && !pending.authorID.isEmpty && !publishedTitle.isEmpty
    }

    /// `places` in the order they are met along `route`. One still being
    /// measured is listed last, without a distance.
    func orderedPlaces(_ places: [TrailPlace], along route: [RouteCoordinate]) -> [TrailPlaceRow] {
        placeRows.rows(of: places, along: route, for: placeOwner)
    }
}
