//
//  HikeDetailView+Community.swift
//  OpenHikes
//
//  The community share control on the hike detail screen: one button, whose
//  look and whose tap both follow from the hike's ``CommunityShareState``,
//  with the forms and alerts a tap leads to.
//
//  A hike already sent leads to a removal request, because the two record
//  names such a request needs live only on the `Hike` row: deleting the hike
//  destroys them, and does not withdraw it. See ``CommunityWithdrawal``.
//

import Foundation
import OpenHikesData
import SwiftData
import SwiftUI

extension HikeDetailView {
    /// Publishes this hike to the community's public database. Apart from the
    /// export and the link under *Share*, because it is the one the hiker
    /// cannot take back alone.
    ///
    /// Absent, not disabled, when this launch has no transport.
    @ViewBuilder var communityShareButton: some View {
        if let transport = communityTransport {
            let publication = CommunityPublicationState(
                submissionID: hike.communitySubmissionID,
                listingID: hike.communityListingID
            )
            // What this hike alone can answer. Whether it retraces a walk
            // already sent needs a fetch, so the share form asks that: see
            // ``CommunityPublishingCheck``. A refused hike keeps its button,
            // because the form says why.
            let eligibility = CommunityPublishingEligibility.of(
                importedFromListingID: hike.importedFromListingID,
                importedAuthorName: hike.importedAuthorName,
                distanceMeters: hike.distanceMeters,
                title: hike.displayTitle
            )
            let contribution = CommunityContributionState(
                submissionID: hike.communityPhotoSubmissionID,
                contributionID: hike.communityPhotoContributionID
            )
            let state = CommunityShareState(
                publication: publication,
                eligibility: eligibility,
                contribution: contribution,
                unfinished: CommunityUploadKind.unfinished(of: hike)
            )
            let appearance = CommunityShareButtonAppearance(state)
            communityControl(state.tap, appearance, transport)
                .accessibilityLabel(appearance.label)
                // The label says where the hike is, the hint what a tap does.
                .accessibilityHint(appearance.hint)
                .accessibilityIdentifier("community-share-button")
                .disabled(state.needsLine && line.pointCount < 2)
                // Asks only for a hike that was sent and not yet seen live.
                // Here, because this control alone reads the answer.
                .task(id: hike.id) {
                    await CommunityPublicationCheck.refresh(hike, transport: transport)
                }
                // The same about its photographs, which are another record
                // type.
                .task(id: hike.id) {
                    await CommunityContributionCheck.refresh(hike, transport: transport)
                }
                .sheet(isPresented: $isSharingToCommunity) {
                    CommunityShareSheet(hike: hike, line: line, transport: transport)
                }
                .sheet(item: $contributionTarget) { target in
                    CommunityPhotoShareSheet(
                        hike: hike,
                        target: target,
                        transport: transport
                    )
                }
                .sheet(isPresented: $isWithdrawingFromCommunity) {
                    // Built here, not held in state: the check above can find
                    // a listing after the menu opened.
                    if let withdrawal = CommunityWithdrawal(hike: hike) {
                        CommunityWithdrawalSheet(withdrawal: withdrawal)
                    }
                }
                .sheet(isPresented: $isWithdrawingPhotosFromCommunity) {
                    if let withdrawal = CommunityWithdrawal(contributedPhotosOf: hike) {
                        CommunityWithdrawalSheet(withdrawal: withdrawal)
                    }
                }
                .alert(
                    publicationLiveness.map(Self.livenessTitle) ?? "",
                    isPresented: $publicationLiveness.isPresent(),
                    presenting: publicationLiveness
                ) { answer in
                    if answer == .takenDown {
                        // Destructive, because it forgets the two record names
                        // a removal request quotes.
                        Button("Reset", role: .destructive) {
                            resetPublication()
                        }
                        .accessibilityIdentifier("community-liveness-reset-button")
                        Button("Cancel", role: .cancel) {
                            // The hike keeps reading published.
                        }
                    } else {
                        Button("OK", role: .cancel) {
                            // Told, not acted on.
                        }
                    }
                } message: { answer in
                    Text(Self.livenessMessage(answer))
                }
                // An alert of its own: see ``isShowingResetRefusal``.
                .alert("Couldn’t reset", isPresented: $isShowingResetRefusal) {
                    Button("OK", role: .cancel) {
                        // Told, not acted on.
                    }
                } message: {
                    Text(Self.resetRefusalMessage)
                }
        }
    }

    @ViewBuilder
    private func communityControl(
        _ tap: CommunityShareTap,
        _ appearance: CommunityShareButtonAppearance,
        _ transport: any CommunityTransporting
    ) -> some View {
        switch tap {
        case .shareForm:
            communityButton(appearance) { isSharingToCommunity = true }
        case .withdrawalForm:
            communityButton(appearance) { isWithdrawingFromCommunity = true }
        case .photoForm(let target):
            communityButton(appearance) { contributionTarget = target }
        case .photoWithdrawalForm:
            communityButton(appearance) { isWithdrawingPhotosFromCommunity = true }
        case .publishedMenu(let contribution):
            communityMenu(appearance) { publishedMenuItems(contribution, transport) }
        case .photographsMenu(let target):
            communityMenu(appearance) { photographsMenuItems(target) }
        case .finishMenu:
            communityMenu(appearance) { finishMenuItems }
        case .finishPhotosMenu(let target):
            communityMenu(appearance) { finishPhotosMenuItems(target) }
        }
    }

    private func communityButton(
        _ appearance: CommunityShareButtonAppearance,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Self.shareButtonRow(appearance)
        }
        .buttonStyle(.plain)
    }

    private func communityMenu(
        _ appearance: CommunityShareButtonAppearance,
        @ViewBuilder items: () -> some View
    ) -> some View {
        Menu(content: items) {
            Self.shareButtonRow(appearance)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
    }

    /// For an upload the review queue was never told about: send the notice,
    /// or ask for the upload back. *Finish Sending* uploads nothing: the form
    /// opens on ``CommunityFinishSendingSection`` because of
    /// ``Hike/pendingCommunityQueueing``.
    @ViewBuilder private var finishMenuItems: some View {
        Button("Finish Sending", systemImage: "paperplane") {
            isSharingToCommunity = true
        }
        .accessibilityIdentifier("community-finish-button")
        Button("Ask for Removal", systemImage: "envelope", role: .destructive) {
            isWithdrawingFromCommunity = true
        }
        .accessibilityIdentifier("community-withdraw-button")
    }

    /// ``finishMenuItems`` about the photographs.
    @ViewBuilder
    private func finishPhotosMenuItems(_ target: CommunityPhotoTarget?) -> some View {
        Button("Finish Sending Photos", systemImage: "paperplane") {
            finishSendingPhotos(to: target)
        }
        .accessibilityIdentifier("community-finish-photos-button")
        Button("Ask for Photo Removal", systemImage: "photo.badge.exclamationmark") {
            isWithdrawingPhotosFromCommunity = true
        }
        .accessibilityIdentifier("community-photo-withdraw-button")
    }

    /// Opens the form that sent the photographs, which opens on finishing
    /// them.
    ///
    /// It needs a real target although finishing uses none: should the
    /// submission turn out to be gone, the form falls back to its strip and
    /// aims the next send at it. A hike with no listing of its own or imported
    /// was sent as a retread, which only ``CommunityPublishingCheck`` can
    /// find. With no target the share form says why.
    private func finishSendingPhotos(to savedTrail: CommunityPhotoTarget?) {
        let known = savedTrail ?? CommunityPhotoTarget.published(
            listingID: hike.communityListingID,
            title: hike.displayTitle
        )
        if let known {
            contributionTarget = known
            return
        }
        Task {
            let resolved = await CommunityPublishingCheck.eligibility(of: hike, in: modelContext)
            if let target = resolved?.photoTarget {
                contributionTarget = target
            } else {
                isSharingToCommunity = true
            }
        }
    }

    /// What a hike that is live offers. Not to share it again: a submission
    /// cannot be amended, so that would list the same walk twice. Photographs
    /// go to the listing there is.
    ///
    /// A set waiting for review is not joined by a second one, or the reviewer
    /// would see the same photographs twice.
    ///
    /// *Check Whether It's Still Live* is there because nothing tells this
    /// device about a takedown. Without it the hike would read published for
    /// ever, send its photographs to a listing that is gone, and be refused as
    /// a retread when shared again. See ``Hike/communityListingID`` for why it
    /// is a tap.
    @ViewBuilder
    private func publishedMenuItems(
        _ contribution: CommunityContributionState,
        _ transport: any CommunityTransporting
    ) -> some View {
        // The listing still shows the line before the edit: see ``RouteEdit``.
        if hike.isSharedCopyOutOfDate {
            Section("The shared copy shows the route before your edit. Ask for its removal, then share this one.") {
                Button("Ask for Removal", systemImage: "envelope", role: .destructive) {
                    isWithdrawingFromCommunity = true
                }
                .accessibilityIdentifier("community-withdraw-edited-button")
            }
        }
        if let target = CommunityPhotoTarget.published(
            listingID: hike.communityListingID,
            title: hike.displayTitle
        ), contribution != .awaitingReview {
            Button(
                contribution == .published
                    ? String(localized: "Add More Photos")
                    : String(localized: "Add Photos to This Trail"),
                systemImage: "photo.badge.plus"
            ) {
                contributionTarget = target
            }
            .accessibilityIdentifier("community-add-photos-button")
        }
        if contribution != .notShared {
            Button("Ask for Photo Removal", systemImage: "photo.badge.exclamationmark") {
                isWithdrawingPhotosFromCommunity = true
            }
            .accessibilityIdentifier("community-photo-withdraw-button")
        }
        Button("Check Whether It’s Still Live", systemImage: "arrow.clockwise") {
            checkWhetherStillLive(transport)
        }
        .accessibilityIdentifier("community-liveness-button")
        // Once: an edited trail has it in the section above.
        if !hike.isSharedCopyOutOfDate {
            Button("Ask for Removal", systemImage: "envelope", role: .destructive) {
                isWithdrawingFromCommunity = true
            }
            .accessibilityIdentifier("community-withdraw-button")
        }
    }

    /// For a trail that is not this hiker's own upload, with their photographs
    /// on it.
    @ViewBuilder
    private func photographsMenuItems(_ target: CommunityPhotoTarget) -> some View {
        Button("Add More Photos", systemImage: "photo.badge.plus") {
            contributionTarget = target
        }
        Button("Ask for Removal", systemImage: "envelope", role: .destructive) {
            isWithdrawingPhotosFromCommunity = true
        }
        .accessibilityIdentifier("community-photo-withdraw-button")
    }

    private static func shareButtonRow(
        _ appearance: CommunityShareButtonAppearance
    ) -> some View {
        PlaceCardActionLabel(title: appearance.label, systemImage: appearance.symbol)
    }

    /// Spends one request on whether this hike's listing is still there.
    ///
    /// ``CommunityPublicationCheck/Liveness/notPublished`` says nothing: it
    /// means the hike stopped being published while the request was in flight,
    /// and the menu has already been rebuilt.
    private func checkWhetherStillLive(_ transport: any CommunityTransporting) {
        Task {
            do {
                switch try await CommunityPublicationCheck.liveness(
                    of: hike,
                    transport: transport
                ) {
                case .live: publicationLiveness = .live
                case .takenDown: publicationLiveness = .takenDown
                case .notPublished: publicationLiveness = nil
                }
            } catch {
                publicationLiveness = .failed
            }
        }
    }

    /// *Reset*, and the sentence a refused save gets, since nothing on screen
    /// changes with one.
    ///
    /// ``CommunityPublicationCheck/forgetPublication(_:save:)`` also answers
    /// `false` for a hike that is gone or has nothing left to forget, as one
    /// reset on another device has. *Couldn’t reset* would be untrue of that
    /// one.
    private func resetPublication() {
        let reset = CommunityPublicationCheck.forgetPublication(hike, save: Self.resetSave)
        guard !reset, hike.isAttached else { return }
        let publication = CommunityPublicationState(
            submissionID: hike.communitySubmissionID,
            listingID: hike.communityListingID
        )
        guard publication != .notShared else { return }
        // A turn later: a presentation asked for while the alert is being
        // dismissed is dropped.
        Task { isShowingResetRefusal = true }
    }

    /// `--ui-test-refuse-publication-reset` refuses the save.
    private static var resetSave: (ModelContext) throws -> Void {
        #if DEBUG
        if AppLaunchEnvironment.refusesPublicationReset {
            return { _ in throw CocoaError(.fileWriteUnknown) }
        }
        #endif
        return { try $0.save() }
    }

    /// Never *rejected*, for the reason the share button's label never is.
    private static func livenessTitle(_ answer: CommunityLivenessAnswer) -> String {
        switch answer {
        case .live: String(localized: "Still published")
        case .takenDown: String(localized: "No longer published")
        case .failed: String(localized: "Couldn’t check")
        }
    }

    /// The taken-down message says what *Reset* costs before it is tapped: the
    /// hiker cannot ask for the hike back afterwards.
    private static func livenessMessage(_ answer: CommunityLivenessAnswer) -> String {
        switch answer {
        case .live:
            String(localized: "This hike is still live, so you can add photos to it.")
        case .takenDown:
            String(
                localized: """
                This hike isn’t in the community list any more. Resetting lets you \
                share it again, but forgets the details needed to ask for its removal.
                """
            )
        case .failed:
            String(localized: "Couldn’t reach the community list, so nothing changed. Try again when you’re online.")
        }
    }

    private static var resetRefusalMessage: String {
        String(localized: "Couldn’t save the reset, so nothing changed. Check again from the same menu to retry.")
    }
}

/// What *Check Whether It's Still Live* came back with:
/// ``CommunityPublicationCheck/Liveness``, and a failure, which the check
/// throws.
enum CommunityLivenessAnswer: Equatable, Sendable {
    /// The question could not be put.
    case failed
    case live
    /// The only answer that offers an action.
    case takenDown
}
