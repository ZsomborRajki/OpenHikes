//
//  CommunityShareButton.swift
//  OpenHikes
//
//  The community share control on a hike's screen: one button, whose look and
//  whose tap both follow from the hike's ``CommunityShareState``, with the
//  forms and alerts a tap leads to. Whether a form comes in a menu is
//  ``CommunityFormControl``'s to say.
//
//  A hike already sent leads to a removal request, because the two record
//  names such a request needs live only on the `Hike` row: deleting the hike
//  destroys them, and does not withdraw it. See ``CommunityWithdrawal``.
//

import OpenHikesData
import SwiftData
import SwiftUI

/// Publishes this hike to the community's public database. Apart from the
/// export and the link under *Share*, because it is the one the hiker cannot
/// take back alone.
///
/// A view of its own, so that its forms and the hike's uploads run this body
/// and not the screen's.
struct CommunityShareButton: View {
    let hike: Hike
    let line: ShownLine
    let transport: any CommunityPublishing
    /// Read by this body alone, never by the screen's.
    @Bindable var session: CommunityButtonSession

    @Environment(\.modelContext) private var modelContext
    /// The form a tap opened.
    @State private var form: CommunityButtonForm?
    /// Not a case of ``CommunityButtonSession/answer``: *Reset* is a button of
    /// the alert that state presents, and SwiftUI opens no alert for an answer
    /// written into the state it is dismissing.
    @State private var isShowingResetRefusal = false

    var body: some View {
        let state = CommunityShareState(of: hike)
        let appearance = CommunityShareButtonAppearance(state)
        control(state.tap, appearance)
            // Where the hike is. What a tap does is the hint, which each
            // control gives itself: one written here would replace it.
            .accessibilityLabel(appearance.label)
            .accessibilityIdentifier("community-share-button")
            // Asks only for a hike that was sent and not yet seen live.
            // Here, because this control alone reads the answer.
            .task(id: hike.id) {
                // One taken up has just been asked about.
                guard await !CommunitySecondCopy.takeUpIfUnshared(on: hike, transport: transport) else { return }
                await CommunityUploadCheck.refresh(.route, of: hike, transport: transport)
            }
            // The same about its photographs, which are another record type.
            .task(id: hike.id) {
                await CommunityUploadCheck.refresh(.photos, of: hike, transport: transport)
            }
            // On the button, which is inside the sheet's contents: see *The
            // map screen* in `AGENTS.md`.
            .sheet(item: $form) { sheet(for: $0) }
            .sheet(item: $session.form) { sheet(for: $0) }
            .alert(
                session.answer?.title ?? "",
                isPresented: $session.answer.isPresent(),
                presenting: session.answer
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
                Text("Couldn’t save the reset, so nothing changed. Check again from the same menu to retry.")
            }
    }

    @ViewBuilder
    private func sheet(for form: CommunityButtonForm) -> some View {
        switch form {
        case .photos(let target):
            CommunityPhotoShareSheet(hike: hike, target: target, transport: transport)
        case .share:
            CommunityShareSheet(hike: hike, line: line, transport: transport)
        // The withdrawals are built here, not held in state: the checks above
        // can find a published record after the menu opened.
        case .withdrawHike:
            if let withdrawal = CommunityWithdrawal(hike: hike) {
                CommunityWithdrawalSheet(withdrawal: withdrawal)
            }
        case .withdrawPhotos:
            if let withdrawal = CommunityWithdrawal(contributedPhotosOf: hike) {
                CommunityWithdrawalSheet(withdrawal: withdrawal)
            }
        }
    }
}

// MARK: - The button, or its menu

private extension CommunityShareButton {
    @ViewBuilder
    func control(_ tap: CommunityShareTap, _ appearance: CommunityShareButtonAppearance) -> some View {
        switch tap {
        case .shareForm:
            formControl(.share, appearance, menuHint: "", isDisabled: tap.isFormDisabled(by: line))
        case .waitingMenu:
            menu(appearance) { waitingMenuItems }
        case .photoForm(let target):
            // The menu of a trail with this hiker's photographs on it.
            let menuHint = CommunityShareButtonAppearance(.photographs(target, .published)).hint
            formControl(.photos(target), appearance, menuHint: menuHint, isDisabled: tap.isFormDisabled(by: line))
        case .waitingPhotosMenu:
            menu(appearance) { waitingPhotosMenuItems }
        case .publishedMenu(let contribution):
            menu(appearance) { publishedMenuItems(contribution) }
        case .photographsMenu(let target):
            menu(appearance) { photographsMenuItems(target) }
        case .finishMenu:
            menu(appearance) { finishMenuItems }
        case .finishPhotosMenu(let target):
            menu(appearance) { finishPhotosMenuItems(target) }
        }
    }

    func formControl(
        _ opened: CommunityButtonForm,
        _ appearance: CommunityShareButtonAppearance,
        menuHint: String,
        isDisabled: Bool
    ) -> some View {
        CommunityFormControl(
            hike: hike,
            appearance: appearance,
            menuHint: menuHint,
            isFormDisabled: isDisabled
        ) {
            form = opened
        } askForPhotoRemoval: {
            form = .withdrawPhotos
        }
    }

    func menu(
        _ appearance: CommunityShareButtonAppearance,
        @ViewBuilder items: () -> some View
    ) -> some View {
        Menu(content: items) {
            PlaceCardActionLabel(title: appearance.label, systemImage: appearance.symbol)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityHint(appearance.hint)
    }

    /// For a hike that was sent and not seen live. The check is there because
    /// nothing tells this device that a submission is gone: without it the hike
    /// would read *waiting for review* for ever, and refuse to be shared again.
    @ViewBuilder var waitingMenuItems: some View {
        Button("Check Whether It’s Still Waiting", systemImage: "arrow.clockwise") {
            checkWhetherStillWaiting(.route)
        }
        .accessibilityIdentifier("community-waiting-check-button")
        PhotoRemovalMenuButton(hike: hike) {
            form = .withdrawPhotos
        }
        Button("Ask for Removal", systemImage: "envelope", role: .destructive) {
            form = .withdrawHike
        }
        .accessibilityIdentifier("community-withdraw-button")
    }

    /// ``waitingMenuItems`` about the photographs.
    @ViewBuilder var waitingPhotosMenuItems: some View {
        waitingPhotosCheckButton
        Button("Ask for Photo Removal", systemImage: "photo.badge.exclamationmark") {
            form = .withdrawPhotos
        }
        .accessibilityIdentifier("community-photo-withdraw-button")
    }

    var waitingPhotosCheckButton: some View {
        Button("Check Whether Photos Are Still Waiting", systemImage: "arrow.clockwise") {
            checkWhetherStillWaiting(.photos)
        }
        .accessibilityIdentifier("community-photos-waiting-check-button")
    }

    /// For an upload the review queue was never told about: send the notice,
    /// or ask for the upload back. *Finish Sending* uploads nothing: the form
    /// opens on ``CommunityFinishSendingSection`` because of
    /// ``Hike/pendingCommunityQueueing``.
    @ViewBuilder var finishMenuItems: some View {
        Button("Finish Sending", systemImage: "paperplane") {
            form = .share
        }
        .accessibilityIdentifier("community-finish-button")
        PhotoRemovalMenuButton(hike: hike) {
            form = .withdrawPhotos
        }
        Button("Ask for Removal", systemImage: "envelope", role: .destructive) {
            form = .withdrawHike
        }
        .accessibilityIdentifier("community-withdraw-button")
    }

    /// ``finishMenuItems`` about the photographs.
    @ViewBuilder
    func finishPhotosMenuItems(_ target: CommunityPhotoTarget?) -> some View {
        Button("Finish Sending Photos", systemImage: "paperplane") {
            finishSendingPhotos(to: target)
        }
        .accessibilityIdentifier("community-finish-photos-button")
        Button("Ask for Photo Removal", systemImage: "photo.badge.exclamationmark") {
            form = .withdrawPhotos
        }
        .accessibilityIdentifier("community-photo-withdraw-button")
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
    func publishedMenuItems(_ contribution: CommunityUploadState) -> some View {
        // The listing still shows the line before the edit: see ``RouteEdit``.
        if hike.isSharedCopyOutOfDate {
            Section("The shared copy shows the route before your edit. Ask for its removal, then share this one.") {
                Button("Ask for Removal", systemImage: "envelope", role: .destructive) {
                    form = .withdrawHike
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
                form = .photos(target)
            }
            .accessibilityIdentifier("community-add-photos-button")
        }
        if contribution == .awaitingReview {
            waitingPhotosCheckButton
        }
        PhotoRemovalMenuButton(hike: hike) {
            form = .withdrawPhotos
        }
        Button("Check Whether It’s Still Live", systemImage: "arrow.clockwise") {
            checkWhetherStillLive()
        }
        .accessibilityIdentifier("community-liveness-button")
        // Once: an edited trail has it in the section above.
        if !hike.isSharedCopyOutOfDate {
            Button("Ask for Removal", systemImage: "envelope", role: .destructive) {
                form = .withdrawHike
            }
            .accessibilityIdentifier("community-withdraw-button")
        }
    }

    /// For a trail that is not this hiker's own upload, with their photographs
    /// on it.
    @ViewBuilder
    func photographsMenuItems(_ target: CommunityPhotoTarget) -> some View {
        Button("Add More Photos", systemImage: "photo.badge.plus") {
            form = .photos(target)
        }
        Button("Ask for Photo Removal", systemImage: "envelope", role: .destructive) {
            form = .withdrawPhotos
        }
        .accessibilityIdentifier("community-photo-withdraw-button")
    }
}

// MARK: - What a tap does

private extension CommunityShareButton {
    func finishSendingPhotos(to savedTrail: CommunityPhotoTarget?) {
        if let known = CommunityButtonForm.finishingPhotos(of: hike, to: savedTrail) {
            form = known
            return
        }
        Task { await session.finishPhotos(ofRetread: hike, in: modelContext) }
    }

    func checkWhetherStillLive() {
        Task { session.answer = await .forListing(of: hike, transport: transport) }
    }

    func checkWhetherStillWaiting(_ kind: CommunityUploadKind) {
        Task { session.answer = await .forWaiting(kind, on: hike, transport: transport) }
    }

    /// *Reset*, and the sentence a refused save gets, since nothing on screen
    /// changes with one.
    func reset(after answer: CommunityLivenessAnswer) {
        guard !answer.reset(hike) else { return }
        // A turn later: a presentation asked for while the alert is being
        // dismissed is dropped.
        Task { isShowingResetRefusal = true }
    }
}

/// The button that opens a form, or a menu of that form and *Ask for Photo
/// Removal* for as long as any set of photographs sent from the hike is known.
///
/// A view of its own, because it reads ``Hike/photos``: a photograph added to
/// the hike runs this body and not ``CommunityShareButton``'s.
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
