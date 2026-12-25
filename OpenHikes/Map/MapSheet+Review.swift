//
//  MapSheet+Review.swift
//  OpenHikes
//
//  The reviewer's two destinations: a queued submission and a queued set of
//  contributed photographs.
//

import SwiftUI

extension MapSheet {
    /// The review screen, or nothing without a transport, which is what fills the
    /// queue the route comes from.
    @ViewBuilder
    func pendingSubmissionDestination(
        _ pending: CommunityPendingSubmission
    ) -> some View {
        if let transport = appModel.communityTransport?.publishing {
            CommunityReviewView(
                pending: pending,
                transport: transport,
                preview: appModel.community.preview,
                // Kept until the route is popped, so the screen a turn of the phone
                // builds in the other host goes on with the same review.
                review: presentation.review(of: pending, in: appModel.communityReview),
                // Back to the list the row was on. The screen has told the queue
                // already, so the row is gone.
                onFinished: { presentation.leave(.pendingSubmission(pending)) },
                // Asked while the screen is going, to tell a turn of the phone from
                // the reviewer leaving, and as a decision lands, which must not
                // empty the path once the reviewer has gone on to something else.
                remainsPushed: { presentation.path.contains(.pendingSubmission(pending)) }
            )
        }
    }

    /// The contributed-photo review screen, on the same terms.
    @ViewBuilder
    func pendingPhotosDestination(
        _ pending: CommunityPendingPhotos
    ) -> some View {
        if let transport = appModel.communityTransport?.publishing {
            CommunityPhotoReviewView(
                pending: pending,
                transport: transport,
                preview: appModel.community.preview,
                decisions: presentation.review(of: pending, in: appModel.communityReview),
                onFinished: { presentation.leave(.pendingPhotos(pending)) },
                remainsPushed: { presentation.path.contains(.pendingPhotos(pending)) }
            )
        }
    }
}
