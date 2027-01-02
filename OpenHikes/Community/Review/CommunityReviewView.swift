//
//  CommunityReviewView.swift
//  OpenHikes
//
//  Where one submission is looked at and published or declined. It shows what a
//  reviewer decides about, the title, the words and the photographs, and leaves
//  out the sections ``CommunityHikeView`` works out for a walker.
//
//  **Two things can be corrected here, and they are not alike.** Anything more
//  is a decline.
//
//  - The **title** is the listing's. Nothing reads a submission's title once a
//    hike is published, so an edited one goes onto
//    ``CommunityPendingSubmission`` and the submission is not touched.
//  - A **photograph** is the submission's. Left out of the listing alone, it
//    could still be fetched by anybody who opens the hike, so the record is
//    rewritten, before the listing exists
//    (``CommunityPublishing/keepOnlyPhotos(_:of:submissionID:staging:)``).
//
//  **A failed action is reported here**, unlike the queue's failed load.
//
//  The form's body reads the phase and what the chrome binds. The title, the
//  keyboard and the places' order are read in `CommunityReviewSections.swift`
//  alone.
//

import Foundation
import SwiftUI

/// One submission, and the decision about it.
struct CommunityReviewView: View {
    private static let routePointsWorthDrawing = 2

    let pending: CommunityPendingSubmission
    let transport: any CommunityPublishing
    /// Written, never read: it puts this submission's route and photograph
    /// places on the map behind the sheet.
    let preview: CommunityMapPreview
    /// What this review has come to so far, kept by the sheet
    /// (``CommunityHikeReviewSession``).
    let review: CommunityHikeReviewSession
    /// Pops the screen, when a decision lands while the route is still on the
    /// stack
    /// (``CommunityReviewDecisions/decide(leaving:ifStill:_:thenForgetting:)``).
    let onFinished: () -> Void
    /// Whether the route is still on the stack, asked as this screen goes and
    /// as a decision lands.
    let remainsPushed: () -> Bool

    /// The phase, the removals and the tasks, shared with
    /// ``CommunityPhotoReviewView``.
    private var decisions: CommunityReviewDecisions<CommunityHikeDetail> { review.decisions }

    var body: some View {
        Form {
            CommunityReviewSubmissionSection(pending: pending, review: review)
            switch decisions.phase {
            case .loading:
                Section { ProgressView("Loading submission…") }
            case .failed(let failure):
                failureSection(failure)
            case .loaded(let detail):
                contentSections(detail)
            }
            CommunityHikeDecisionSection(pending: pending, review: review, publish: { publish() })
        }
        // What the side panel stands as tall as (``SidePanelFit``).
        .fitsSidePanel()
        .modifier(
            CommunityReviewChrome(
                title: "Review",
                listing: pending.prospectiveListing,
                preview: preview,
                declineQuestion: "Decline this submission?",
                declineWarning: """
                The route and photos are deleted for good. \
                The hiker is not told, and their app goes on reading \
                “waiting for review” until they check.
                """,
                isConfirmingDecline: Bindable(decisions).isConfirmingDecline,
                queue: decisions.queue,
                begin: { decisions.begin(loading: download, thenShowing: showOnMap) },
                remainsPushed: remainsPushed,
                decline: { decline() }
            )
        )
    }
}

// MARK: - What is being decided

private extension CommunityReviewView {
    @ViewBuilder
    func contentSections(_ detail: CommunityHikeDetail) -> some View {
        Section("Description") {
            if let description = detail.trackDescription, !description.isEmpty {
                Text(description)
            } else {
                Text("Nothing written.")
                    .foregroundStyle(.secondary)
            }
        }

        if !detail.places.isEmpty {
            CommunityReviewPlaceSection(places: detail.places, route: detail.route, review: review)
        }

        // By the record and not by what arrived: a photograph that did not
        // download is published too.
        if detail.photoFileURLs.isEmpty, detail.photosOnRecord == 0 {
            Section("Photos") {
                Text("None.")
                    .foregroundStyle(.secondary)
            }
        } else {
            photosSection(detail)
        }

        // Only when there is nothing to draw, or the empty map would read as
        // one that failed.
        if detail.route.count < Self.routePointsWorthDrawing {
            Section("Route") {
                Text("Too short to draw.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("review-route-undrawable")
            }
        }
    }

    /// The photographs, each one removable on its own.
    func photosSection(_ detail: CommunityHikeDetail) -> some View {
        CommunityReviewPhotoStrip(
            subject: detail,
            decisions: decisions,
            // Leaving every photograph out still publishes the walk.
            emptiedMessage: nil,
            emptyMessage: "None arrived.",
            showOnMap: showPhotosOnMap
        )
    }

    func failureSection(_ failure: CommunityFailure) -> some View {
        CommunityRetryableFailureSection(failure: failure.aboutSubmission, identifier: "review-failure") {
            decisions.retry(loading: download, thenShowing: showOnMap)
        }
    }
}

// MARK: - Deciding

private extension CommunityReviewView {
    /// Downloads the submission into the staging directory this visit owns.
    func download(into staging: URL) async throws -> CommunityHikeDetail {
        try await transport.detail(ofPending: pending, downloadingInto: staging)
    }

    /// The route and the photographs, once the submission has arrived. A
    /// removal moves only the pins (``showPhotosOnMap(_:)``).
    func showOnMap(_ detail: CommunityHikeDetail) {
        preview.loaded(detail.route, of: pending.prospectiveListing)
        showPhotosOnMap(detail)
    }

    /// Where each photograph was taken, filtered through the removals on every
    /// call, so that the strip and the pins cannot drift apart.
    ///
    /// No opener: this strip decides what stays, and its pins have no gallery.
    func showPhotosOnMap(_ detail: CommunityHikeDetail) {
        preview.photosLoaded(
            decisions.keptPreviewPhotos(of: detail),
            of: pending.prospectiveListing,
            onOpen: nil
        )
    }
}

/// Not private, so that a suite can decide as the buttons do.
extension CommunityReviewView {
    func decline() {
        decisions.decide(leaving: onFinished, ifStill: remainsPushed) {
            try await transport.decline(.route, submissionID: pending.submissionID)
        } thenForgetting: {
            decisions.queue.forget(pending)
        }
    }

    func publish() {
        guard review.canPublish(pending), let detail = decisions.subject else { return }
        decisions.decide(leaving: onFinished, ifStill: remainsPushed) {
            let count = try await decisions.publishedPhotoCount(of: detail) { kept, staging in
                try await transport.keepOnlyPhotos(
                    kept, of: .route, submissionID: pending.submissionID, staging: staging
                )
            }
            var decided = pending
            // The reviewer's title, which is the listing's alone. The start and
            // the length are the transport's, from the route that was shown.
            decided.title = review.publishedTitle
            // What the record will serve. A listing that claims more opens a
            // shorter gallery than it said, and one that claims fewer hides a
            // photograph anybody can still fetch.
            decided.photoCount = count
            try await transport.publish(decided, reviewed: detail.route)
        } thenForgetting: {
            decisions.queue.forget(pending)
        }
    }
}
