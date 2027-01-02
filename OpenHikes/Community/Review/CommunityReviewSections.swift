//
//  CommunityReviewSections.swift
//  OpenHikes
//
//  The parts of a hike's review that read what the rest of the form does not,
//  each a view of its own, or every keystroke in the title and every move of the
//  keyboard would run the whole form (*Render isolation, in practice* in
//  `AGENTS.md`).
//

import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftUI

/// The title and credit, which are what a listing is found and read by. The
/// title is a field, for the reviewer to correct.
struct CommunityReviewSubmissionSection: View {
    let pending: CommunityPendingSubmission
    let review: CommunityHikeReviewSession

    private var distanceMeters: Double {
        review.decisions.subject?.listing.distanceMeters ?? pending.distanceMeters
    }

    var body: some View {
        Section {
            LabeledContent("Title") {
                CommunityReviewTitleField(review: review)
            }
            LabeledContent("Credit") {
                // An empty credit is ordinary, so it says so.
                Text(pending.authorName.isEmpty ? String(localized: "None given") : pending.authorName)
                    .foregroundStyle(pending.authorName.isEmpty ? .secondary : .primary)
            }
            LabeledContent("Hiked") {
                Text(pending.hikeDate.formatted(date: .abbreviated, time: .omitted))
            }
            LabeledContent("Distance") {
                // Formatted as ``CommunityHikeRow`` does, so that the reviewer
                // approves the figure the row will show: the route's own, once it
                // has arrived.
                Text(HikeFormat.length(distanceMeters))
                    .accessibilityLabel(HikeFormat.spokenLength(distanceMeters))
            }
        } header: {
            Text("Submission")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Sent \(pending.noticedAt.formatted(date: .abbreviated, time: .shortened))")
                if review.publishedTitle != pending.title {
                    // What the hiker called it stays in front of the reviewer,
                    // because an edit is judged against it.
                    Text("Sent as “\(pending.title)”")
                        .accessibilityIdentifier("review-original-title")
                }
            }
        }
    }
}

/// The title, as a field the reviewer can correct. A view of its own, because
/// it holds the field's focus, which runs its view again whenever the keyboard
/// comes or goes.
private struct CommunityReviewTitleField: View {
    let review: CommunityHikeReviewSession

    /// Whether the title field has the keyboard. Written by the *Done* button
    /// alone.
    @FocusState private var isEditingTitle: Bool

    /// Written out because ``isEditingTitle`` is private, which would make the
    /// memberwise initializer private too.
    init(review: CommunityHikeReviewSession) {
        self.review = review
    }

    var body: some View {
        TextField("Title", text: Bindable(review).titleDraft)
            .multilineTextAlignment(.trailing)
            .disabled(review.decisions.isDeciding)
            .focused($isEditingTitle)
            .submitLabel(.done)
            // Without this button a reviewer who has corrected a name cannot
            // reach the decision: the keyboard covers what is left of a sheet
            // at half height, and a `Form` builds its rows lazily, so *Publish*
            // and *Decline* are not there to scroll to.
            //
            // A keyboard accessory that comes and goes with its field stops the
            // app from ever reporting itself idle, which costs a UI test 60
            // seconds a gesture. Here the field and the accessory are both
            // always in the hierarchy.
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    RoleButton(.confirm) { isEditingTitle = false }
                        .accessibilityIdentifier("keyboard-done")
                }
            }
            .accessibilityIdentifier("review-title-field")
    }
}

/// Every place's name and note, and what it says OpenStreetMap says of it. The
/// author wrote them and everybody who opens or saves the hike will read them,
/// so they are reviewed like the description.
///
/// In the order they are met along the route, which is measured once for the
/// review (``CommunityHikeReviewSession/orderedPlaces(_:along:)``).
struct CommunityReviewPlaceSection: View {
    let places: [TrailPlace]
    let route: [RouteCoordinate]
    let review: CommunityHikeReviewSession

    var body: some View {
        Section("Places") {
            ForEach(review.orderedPlaces(places, along: route)) { row in
                TrailPlaceRowView(row: row, noteLineLimit: nil)
                if let osm = row.place.osm {
                    CommunityReviewPlaceClaims(osm: osm)
                }
            }
        }
        .accessibilityIdentifier("review-places")
    }
}

/// The OpenStreetMap element a place claims to be, and the facts that came with
/// it. As written and never as links: a reviewer reads an address and does not
/// follow it.
private struct CommunityReviewPlaceClaims: View {
    let osm: TrailPlaceOSM

    var body: some View {
        if let address = osm.url?.absoluteString {
            Text(verbatim: address)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        ForEach(osm.facts, id: \.kind) { fact in
            LabeledContent(fact.kind.label) {
                Text(verbatim: fact.value)
            }
            .font(.footnote)
        }
    }
}

/// *Publish* and *Decline* for a hike, and what the footer says about them. A
/// view of its own, because whether *Publish* may be pressed changes with the
/// title's every keystroke.
struct CommunityHikeDecisionSection: View {
    let pending: CommunityPendingSubmission
    let review: CommunityHikeReviewSession
    let publish: () -> Void

    var body: some View {
        CommunityReviewDecisionSection(
            isDeciding: review.decisions.isDeciding,
            canPublish: review.canPublish(pending),
            publishIdentifier: "review-publish",
            declineIdentifier: "review-decline",
            publish: publish,
            decline: { review.decisions.isConfirmingDecline = true },
            footer: { footer }
        )
    }

    @ViewBuilder private var footer: some View {
        if pending.authorID.isEmpty {
            // Should be impossible, because only a signed-in account can create
            // a submission.
            Text(
                """
                This submission has no creator recorded, so a published \
                listing would be invisible and nobody could block its \
                author. It cannot be published.
                """
            )
        } else if !review.decisions.hasLoaded {
            // What the button is disabled by
            // (``CommunityHikeReviewSession/canPublish(_:)``). Declining stays
            // available.
            Text("Publishing waits for the description and photos to load.")
        } else if review.publishedTitle.isEmpty {
            Text("A hike needs a title. Put one back to publish this.")
        } else {
            Text("Publishing makes this visible to everybody, immediately.")
        }
    }
}
