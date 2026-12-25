//
//  HikeDetailView+Community.swift
//  OpenHikes
//
//  The community share control on the hike detail screen: one button, whose
//  look and whose tap both follow from the hike's ``CommunityShareState``,
//  with the forms and alerts a tap leads to. Whether a form comes in a menu is
//  ``CommunityFormControl``'s to say.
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
            let state = CommunityShareState(
                publication: CommunityUploadKind.route.state(of: hike),
                eligibility: eligibility,
                contribution: CommunityUploadKind.photos.state(of: hike),
                unfinished: CommunityUploadKind.unfinished(of: hike)
            )
            let appearance = CommunityShareButtonAppearance(state)
            communityControl(state.tap, appearance, transport)
                // Where the hike is. What a tap does is the hint, which each
                // control gives itself: one written here would replace it.
                .accessibilityLabel(appearance.label)
                .accessibilityIdentifier("community-share-button")
                // The share form is disabled on its own, because a menu round
                // it holds what needs no line.
                .disabled(state.needsLine && state.tap != .shareForm && line.pointCount < 2)
                // Asks only for a hike that was sent and not yet seen live.
                // Here, because this control alone reads the answer.
                .task(id: hike.id) {
                    await CommunityUploadCheck.refresh(.route, of: hike, transport: transport)
                }
                // The same about its photographs, which are another record
                // type.
                .task(id: hike.id) {
                    await CommunityUploadCheck.refresh(.photos, of: hike, transport: transport)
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
                    publicationLiveness?.title ?? "",
                    isPresented: $publicationLiveness.isPresent(),
                    presenting: publicationLiveness
                ) { answer in
                    if answer.offersReset {
                        // Destructive, because it forgets the record names a
                        // removal request quotes.
                        Button("Reset", role: .destructive) {
                            reset(after: answer)
                        }
                        .accessibilityIdentifier("community-liveness-reset-button")
                        Button("Cancel", role: .cancel) {
                            // The hike keeps reading as it did.
                        }
                    } else {
                        Button("OK", role: .cancel) {
                            // Told, not acted on.
                        }
                    }
                } message: { answer in
                    Text(answer.message)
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
            communityButton(appearance, menuHint: "", isFormDisabled: line.pointCount < 2) {
                isSharingToCommunity = true
            }
        case .waitingMenu:
            communityMenu(appearance) { waitingMenuItems(transport) }
        case .photoForm(let target):
            // The menu of a trail with this hiker's photographs on it.
            let menuHint = CommunityShareButtonAppearance(.photographs(target, .published)).hint
            communityButton(appearance, menuHint: menuHint, isFormDisabled: false) { contributionTarget = target }
        case .waitingPhotosMenu:
            communityMenu(appearance) { waitingPhotosMenuItems(transport) }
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
        menuHint: String,
        isFormDisabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        CommunityFormControl(
            hike: hike,
            appearance: appearance,
            menuHint: menuHint,
            isFormDisabled: isFormDisabled,
            openForm: action
        ) {
            isWithdrawingPhotosFromCommunity = true
        }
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
        .accessibilityHint(appearance.hint)
    }

    /// For a hike that was sent and not seen live. The check is there because
    /// nothing tells this device that a submission is gone: without it the hike
    /// would read *waiting for review* for ever, and refuse to be shared again.
    @ViewBuilder
    private func waitingMenuItems(_ transport: any CommunityTransporting) -> some View {
        Button("Check Whether It’s Still Waiting", systemImage: "arrow.clockwise") {
            checkWhetherStillWaiting(.route, transport)
        }
        .accessibilityIdentifier("community-waiting-check-button")
        PhotoRemovalMenuButton(hike: hike) {
            isWithdrawingPhotosFromCommunity = true
        }
        Button("Ask for Removal", systemImage: "envelope", role: .destructive) {
            isWithdrawingFromCommunity = true
        }
        .accessibilityIdentifier("community-withdraw-button")
    }

    /// ``waitingMenuItems(_:)`` about the photographs.
    @ViewBuilder
    private func waitingPhotosMenuItems(_ transport: any CommunityTransporting) -> some View {
        waitingPhotosCheckButton(transport)
        Button("Ask for Photo Removal", systemImage: "photo.badge.exclamationmark") {
            isWithdrawingPhotosFromCommunity = true
        }
        .accessibilityIdentifier("community-photo-withdraw-button")
    }

    private func waitingPhotosCheckButton(_ transport: any CommunityTransporting) -> some View {
        Button("Check Whether Photos Are Still Waiting", systemImage: "arrow.clockwise") {
            checkWhetherStillWaiting(.photos, transport)
        }
        .accessibilityIdentifier("community-photos-waiting-check-button")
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
        PhotoRemovalMenuButton(hike: hike) {
            isWithdrawingPhotosFromCommunity = true
        }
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
        _ contribution: CommunityUploadState,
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
        if contribution == .awaitingReview {
            waitingPhotosCheckButton(transport)
        }
        PhotoRemovalMenuButton(hike: hike) {
            isWithdrawingPhotosFromCommunity = true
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
        Button("Ask for Photo Removal", systemImage: "envelope", role: .destructive) {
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

    /// Spends up to two requests on where a waiting upload has got to.
    /// ``CommunityWaitingCheck/Standing/notWaiting`` says nothing, for the
    /// reason ``checkWhetherStillLive(_:)`` gives.
    private func checkWhetherStillWaiting(
        _ kind: CommunityUploadKind,
        _ transport: any CommunityTransporting
    ) {
        Task {
            do {
                switch try await CommunityWaitingCheck.standing(of: kind, hike: hike, transport: transport) {
                case .gone(let submissionID): publicationLiveness = .gone(kind, submissionID: submissionID)
                case .notWaiting: publicationLiveness = nil
                case .published: publicationLiveness = .published(kind)
                case .waiting: publicationLiveness = .waiting(kind)
                }
            } catch {
                publicationLiveness = .failed
            }
        }
    }

    /// *Reset*, and the sentence a refused save gets, since nothing on screen
    /// changes with one.
    ///
    /// Forgetting also answers `false` for a hike that is gone or has nothing
    /// left to forget, as one reset on another device has. *Couldn’t reset*
    /// would be untrue of that one.
    private func reset(after answer: CommunityLivenessAnswer) {
        let wasRefused: Bool
        switch answer {
        case let .gone(kind, submissionID):
            let reset = CommunityWaitingCheck.forget(kind, submissionID: submissionID, of: hike, save: Self.resetSave)
            wasRefused = !reset && kind.isWaiting(for: submissionID, on: hike)
        case .takenDown:
            let reset = CommunityPublicationCheck.forgetPublication(hike, save: Self.resetSave)
            wasRefused = !reset && hike.isAttached && CommunityUploadKind.route.state(of: hike) != .notShared
        case .failed, .live, .published, .waiting:
            return
        }
        guard wasRefused else { return }
        // A turn later: a presentation asked for while the alert is being
        // dismissed is dropped.
        Task { isShowingResetRefusal = true }
    }

    /// `--ui-test-refuse-publication-reset` refuses the save.
    private static var resetSave: (ModelContext) throws -> Void {
        #if DEBUG
        if AppLaunchEnvironment.launch.refusesPublicationReset {
            return { _ in throw CocoaError(.fileWriteUnknown) }
        }
        #endif
        return { try $0.save() }
    }

    private static var resetRefusalMessage: String {
        String(localized: "Couldn’t save the reset, so nothing changed. Check again from the same menu to retry.")
    }
}

/// The button that opens a form, or a menu of that form and *Ask for Photo
/// Removal* for as long as any set of photographs sent from the hike is known.
///
/// A view of its own, because the screen never reads ``Hike/photos``.
struct CommunityFormControl: View {
    let hike: Hike
    let appearance: CommunityShareButtonAppearance
    /// What a tap does while there is a menu, in place of the appearance's.
    let menuHint: String
    let isFormDisabled: Bool
    let openForm: () -> Void
    let askForPhotoRemoval: () -> Void

    var body: some View {
        Group {
            if CommunityWithdrawal(contributedPhotosOf: hike) == nil {
                Button(action: openForm) { row }
                    .disabled(isFormDisabled)
                    .accessibilityHint(appearance.hint)
            } else {
                Menu {
                    Button(appearance.label, systemImage: appearance.symbol, action: openForm)
                        .disabled(isFormDisabled)
                        .accessibilityHint(appearance.hint)
                        .accessibilityIdentifier("community-form-button")
                    PhotoRemovalMenuButton(hike: hike, action: askForPhotoRemoval)
                } label: {
                    row
                }
                .menuStyle(.button)
                .accessibilityHint(menuHint)
            }
        }
        .buttonStyle(.plain)
    }

    private var row: some View {
        PlaceCardActionLabel(title: appearance.label, systemImage: appearance.symbol)
    }
}

/// *Ask for Photo Removal*, for as long as any set sent from the hike is known:
/// the last one can be gone and an earlier one still up.
///
/// A view of its own for the reason ``CommunityFormControl`` is.
private struct PhotoRemovalMenuButton: View {
    let hike: Hike
    let action: () -> Void

    var body: some View {
        if CommunityWithdrawal(contributedPhotosOf: hike) != nil {
            Button("Ask for Photo Removal", systemImage: "photo.badge.exclamationmark", action: action)
                .accessibilityIdentifier("community-photo-withdraw-button")
        }
    }
}
