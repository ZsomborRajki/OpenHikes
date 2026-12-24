//
//  CommunityPhotoReviewView.swift
//  OpenHikes
//
//  Where one set of contributed photographs is looked at and published or
//  declined.
//
//  It is judged against a trail it names, so the question is whether the
//  pictures were taken there, and the pins on the map behind the sheet are what
//  answers it. The trail's own line is not fetched, which would be a second
//  query for each queue entry.
//
//  **An empty set is a decline.** Which photographs go is the one thing a
//  reviewer may change. On a hike, leaving every one out still publishes the
//  walk. Here the photographs *are* the submission, so *Publish* is not
//  offered.
//

import Foundation
import SwiftUI

/// One contributed set, and the decision about it.
struct CommunityPhotoReviewView: View {
    let pending: CommunityPendingPhotos
    let transport: any CommunityTransporting
    /// Written, never read: it puts these photographs' places on the map behind
    /// the sheet.
    var browser: CommunityBrowser
    /// The phase, the removals and the tasks. Kept by the sheet, because a turn
    /// of the phone builds this screen again (``CommunityHikeReviewSession``).
    let decisions: CommunityReviewDecisions<CommunityPhotoContribution>
    /// Pops the screen, when a decision lands while the route is still on the
    /// stack
    /// (``CommunityReviewDecisions/decide(leaving:ifStill:_:thenForgetting:)``).
    let onFinished: () -> Void
    /// Whether the route is still on the stack, asked as this screen goes and
    /// as a decision lands.
    let remainsPushed: () -> Bool

    /// Whether publishing this would produce a record anybody can use: the
    /// photographs have arrived, somebody can be blocked over them, and at
    /// least one is left.
    private var canPublish: Bool {
        decisions.canDecide && !pending.authorID.isEmpty && decisions.keptPhotoCount > 0
    }

    var body: some View {
        Form {
            contributionSection
            switch decisions.phase {
            case .loading:
                Section { ProgressView("Loading photos…") }
            case .failed(let failure):
                failureSection(failure)
            case .loaded(let contribution):
                photosSection(contribution)
            }
            decisionSection
        }
        // What the side panel stands as tall as (``SidePanelFit``).
        .fitsSidePanel()
        .modifier(
            CommunityReviewChrome(
                title: "Review Photos",
                listing: pending.prospectiveListing,
                browser: browser,
                declineQuestion: "Decline these photos?",
                declineWarning: """
                The photos are deleted for good. The hiker is not told, and their \
                app goes on reading “waiting for review” until they check. The \
                trail itself is not touched.
                """,
                isConfirmingDecline: Bindable(decisions).isConfirmingDecline,
                decisionFailure: Bindable(decisions).decisionFailure,
                begin: { decisions.begin(loading: download, thenShowing: showOnMap) },
                remainsPushed: remainsPushed,
                decline: { decline() }
            )
        )
    }
}

// MARK: - What is being decided

private extension CommunityPhotoReviewView {
    /// Who sent these, when the walk was, and which trail they claim to be of.
    ///
    /// The trail is shown by its identity, which is what publishing writes. A
    /// name would be the contributor's own claim.
    var contributionSection: some View {
        Section {
            LabeledContent("Credit") {
                Text(pending.authorName.isEmpty ? String(localized: "None given") : pending.authorName)
                    .foregroundStyle(pending.authorName.isEmpty ? .secondary : .primary)
            }
            LabeledContent("Hiked") {
                Text(pending.takenOn.formatted(date: .abbreviated, time: .omitted))
            }
            LabeledContent("Trail") {
                Text(pending.listingID)
                    .font(.caption.monospaced())
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
            .accessibilityIdentifier("photo-review-target")
        } header: {
            Text(
                pending.isCurated
                    ? String(localized: "Photos for an OpenStreetMap trail")
                    : String(localized: "Photos for a hike")
            )
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Sent \(pending.noticedAt.formatted(date: .abbreviated, time: .shortened))")
                // The pins are the whole of the evidence that these pictures
                // are of this trail.
                Text("Their places are on the map behind this sheet.")
            }
        }
    }

    /// The photographs, each one removable on its own.
    func photosSection(_ contribution: CommunityPhotoContribution) -> some View {
        CommunityReviewPhotoStrip(
            subject: contribution,
            decisions: decisions,
            // An empty set is a decline (see this file's header).
            emptiedMessage: "Nothing left to publish. Decline these instead.",
            emptyMessage: "None arrived.",
            showOnMap: showOnMap
        )
    }

    func failureSection(_ failure: CommunityFailure) -> some View {
        CommunityRetryableFailureSection(failure: failure.aboutSubmission, identifier: "photo-review-failure") {
            decisions.retry(loading: download, thenShowing: showOnMap)
        }
    }
}

// MARK: - Deciding

private extension CommunityPhotoReviewView {
    var decisionSection: some View {
        CommunityReviewDecisionSection(
            isDeciding: decisions.isDeciding,
            canPublish: canPublish,
            publishIdentifier: "photo-review-publish",
            declineIdentifier: "photo-review-decline",
            publish: { publish() },
            decline: { decisions.isConfirmingDecline = true },
            footer: {
                decisionFooter
            }
        )
    }

    @ViewBuilder var decisionFooter: some View {
        if pending.authorID.isEmpty {
            Text(
                """
                This submission has no creator recorded, so nobody could block \
                whoever sent it. It cannot be published.
                """
            )
        } else if !decisions.hasLoaded {
            Text("Publishing waits for the photos to load.")
        } else if decisions.keptPhotoCount == 0 {
            Text("Every photo is left out, so there is nothing to publish.")
        } else {
            Text("Publishing puts these on the trail for everybody, immediately.")
        }
    }

    /// Downloads the contribution into the staging directory this visit owns.
    func download(into staging: URL) async throws -> CommunityPhotoContribution {
        try await transport.photos(ofPending: pending, downloadingInto: staging)
    }

    /// Where the photographs that are still going were taken. No opener: this
    /// strip decides what stays, and its pins have no gallery.
    func showOnMap(_ contribution: CommunityPhotoContribution) {
        browser.previewPhotosLoaded(
            decisions.keptPreviewPhotos(of: contribution),
            of: pending.prospectiveListing,
            onOpen: nil
        )
    }

    func decline() {
        decisions.decide(leaving: onFinished, ifStill: remainsPushed) {
            try await transport.decline(.photos, submissionID: pending.photoSubmissionID)
        } thenForgetting: {
            decisions.queue.forget(pending)
        }
    }
}

extension CommunityPhotoReviewView {
    /// Not private, so that a suite can publish as the button does.
    func publish() {
        guard canPublish, let contribution = decisions.subject else { return }
        decisions.decide(leaving: onFinished, ifStill: remainsPushed) {
            let count = try await decisions.publishedPhotoCount(of: contribution) { kept, staging in
                try await transport.keepOnlyPhotos(
                    kept, of: .photos, submissionID: pending.photoSubmissionID, staging: staging
                )
            }
            var decided = pending
            decided.photoCount = count
            try await transport.publishPhotos(decided)
        } thenForgetting: {
            decisions.queue.forget(pending)
        }
    }
}
