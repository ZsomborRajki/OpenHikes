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
    /// Offers this hike to the community, beside the GPX export.
    ///
    /// Two share buttons rather than one menu, because they are not two ways
    /// of doing the same thing: the GPX export hands a file to whatever the
    /// hiker chooses and OpenHikes never sees it again, while this publishes
    /// to a database other people read. Folding them into one control would
    /// make the second reachable by a gesture learned for the first, and the
    /// second is the one that cannot be taken back by the person who made it.
    ///
    /// Free, like the rest of the community feature. Publishing sat behind the
    /// subscription once, on the grounds that a published hike is storage and
    /// downloads the developer pays for; what that bought instead was a list
    /// most of the app's hikers could read and not add to, which is the one
    /// shape a shared list cannot recover from. Nothing about payment ever
    /// decided what reaches other people's screens — see ``CommunitySchema``,
    /// where a person reviewing every submission still does.
    ///
    /// Absent rather than disabled when this launch has no transport — a
    /// hosted test or UI automation, which must not write to a real shared
    /// database. A disabled button would be a promise the launch cannot keep.
    @ViewBuilder var communityShareButton: some View {
        if let transport = communityTransport {
            let publication = CommunityPublicationState(
                submissionID: hike.communitySubmissionID,
                listingID: hike.communityListingID
            )
            // The two rules that can be answered from this hike alone. The
            // third — whether it retraces something already sent — needs a
            // fetch and a pass over other routes, so the share form asks that
            // one when it opens; see ``CommunityPublishingCheck``.
            //
            // A refused hike keeps its button and opens the form, which
            // refuses and says why. Disabling the glyph instead would leave a
            // hiker looking at a dimmed control with no explanation anywhere
            // on the screen, which is the dead end the keyless provider rows
            // were fixed for one screen over.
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
                // A state's name says where the hike is, not what a tap will
                // do, so the hint is where that is explained.
                .accessibilityHint(appearance.hint)
                .accessibilityIdentifier("community-share-button")
                .disabled(state.needsLine && line.pointCount < 2)
                // Asks once per appearance, and only for a hike that has been
                // sent and not yet seen live — see
                // ``CommunityPublicationCheck``. Here rather than on the detail
                // view's body because this control is the only thing that reads
                // the answer.
                .task(id: hike.id) {
                    await CommunityPublicationCheck.refresh(hike, transport: transport)
                }
                // And the same question about the other pair of columns, which
                // is a *different* request against a different record type and
                // is asked only for a hike that has contributed photographs
                // and not yet seen them live. Both are cheap in the case that
                // matters — a hike that has done neither asks nothing at all.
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
                    // Built here rather than held in state: the hike is the
                    // source of both record names, and a value captured when
                    // the menu opened could name a listing the refresh above
                    // has since found.
                    if let withdrawal = CommunityWithdrawal(hike: hike) {
                        CommunityWithdrawalSheet(withdrawal: withdrawal)
                    }
                }
                .sheet(isPresented: $isWithdrawingPhotosFromCommunity) {
                    // The same form about the other pair of record names, and
                    // built here for the same reason.
                    if let withdrawal = CommunityWithdrawal(contributedPhotosOf: hike) {
                        CommunityWithdrawalSheet(withdrawal: withdrawal)
                    }
                }
                // An alert rather than a sheet: all three answers are one
                // sentence, and one of them needs a decision made on top of
                // the sentence. A sheet for that would be a screen whose whole
                // content is a line of text, which is what the refusal form
                // already is and is only tolerable there because it explains a
                // rule.
                .alert(
                    publicationLiveness.map(Self.livenessTitle) ?? "",
                    isPresented: $publicationLiveness.isPresent(),
                    presenting: publicationLiveness
                ) { answer in
                    if answer == .takenDown {
                        // Destructive because it throws away the two record
                        // names a removal request quotes, which is the one
                        // thing here that cannot be undone from this screen.
                        Button("Reset", role: .destructive) {
                            resetPublication()
                        }
                        .accessibilityIdentifier("community-liveness-reset-button")
                        Button("Cancel", role: .cancel) {
                            // Dismissal is the whole action: the hike keeps
                            // reading published, which is what it read before.
                        }
                    } else {
                        Button("OK", role: .cancel) {
                            // Nothing to decide — these two answers are told,
                            // not acted on.
                        }
                    }
                } message: { answer in
                    Text(Self.livenessMessage(answer))
                }
                // A second alert rather than a fourth answer above, because
                // *Reset* is a button of that one: an answer written back into
                // the state it is dismissing is one SwiftUI never opens an
                // alert for. The trail maker's Save and its refusal are two
                // alerts for the same reason.
                .alert("Couldn’t reset", isPresented: $isShowingResetRefusal) {
                    Button("OK", role: .cancel) {
                        // Told, not acted on: the hike reads the way it did.
                    }
                } message: {
                    Text(Self.resetRefusalMessage)
                }
        }
    }

    /// A button where there is one thing to do, a menu where there is a
    /// choice.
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

    /// What a hike offers when its upload is in the public database and the
    /// review queue was never told: send the notice that is missing, or ask
    /// for the upload back. *Finish Sending* alone would leave a hiker who no
    /// longer wants it published no way out but through sending it.
    ///
    /// Neither item uploads anything. *Finish Sending* opens the form that
    /// sent it, which opens on ``CommunityFinishSendingSection`` because the
    /// hike remembers — see ``Hike/pendingCommunityQueueing``.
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

    /// Opens the form that sent the photographs, which opens on finishing them.
    ///
    /// That form has to be built with a target although it uses none while
    /// finishing, and a made-up one is worse than none: should the notice turn
    /// out to be for a submission that is gone, the form falls back to its
    /// strip and would aim the next send at it. So the target is one this hike
    /// really has — an import's listing, or its own — and a hike with neither
    /// was sent as a retread of an earlier walk, which only
    /// ``CommunityPublishingCheck`` can find. Failing that, or when the check
    /// could not be made, the share form, which asks again and says why the
    /// photographs have nowhere to go.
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

    /// What a hike that is already live offers, which is no longer a second
    /// copy of itself.
    ///
    /// *Share Again* used to be the first item here, and it was the duplicate
    /// this whole gate exists to refuse — dressed as an amendment. A
    /// submission cannot be amended, by ``CommunitySchema``'s design, so
    /// sharing again made a **second** listing of the same walk and pointed
    /// this device at it: the original stayed live, stayed findable, and was
    /// now the copy the hiker could no longer see. The one thing a hiker
    /// actually comes back here to do — add the photographs they got off the
    /// camera after the walk went up — went to the wrong place entirely.
    ///
    /// So the item is the contribution: the pictures go onto the listing that
    /// already exists, which is the only shape this schema has for adding
    /// anything to a published hike. See
    /// ``CommunityPhotoTarget/published(listingID:title:)``.
    ///
    /// It is missing on purpose while a set is waiting for review: a second set
    /// must not join it, because the reviewer would be looking at the same
    /// photographs twice. What that state offers instead is the way to ask for
    /// them back.
    ///
    /// An amended *route* has no item any more, and that is a real loss stated
    /// plainly: the walk that is live is the walk that was sent. Sending a
    /// corrected one is a takedown of the first followed by a fresh share,
    /// which is what the removal request is for and what it always had to be —
    /// what changed is that the app no longer offers a shortcut that quietly
    /// skips the takedown.
    ///
    /// That route only leads anywhere because of the third item. A takedown is
    /// something a reviewer does elsewhere, and nothing tells this device — so
    /// without *Check Whether It's Still Live* the hike would read published
    /// forever, aim its photographs at a listing that is gone, and refuse a
    /// re-recording of the same walk as a retread. The fresh share the
    /// paragraph above promises would be unreachable. See
    /// ``checkWhetherStillLive(_:)``, and ``Hike/communityListingID`` for why
    /// the ask is a tap rather than something this screen does on its own.
    @ViewBuilder
    private func publishedMenuItems(
        _ contribution: CommunityContributionState,
        _ transport: any CommunityTransporting
    ) -> some View {
        // A published trail edited since it was sent: the listing still shows
        // the old line, and a submission cannot be amended. Said here, over
        // the removal request it points to — the owner's decision, and the
        // only path to publishing an amended route. See ``RouteEdit``.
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
        // Once, not twice: an edited trail carries it in the section above.
        if !hike.isSharedCopyOutOfDate {
            Button("Ask for Removal", systemImage: "envelope", role: .destructive) {
                isWithdrawingFromCommunity = true
            }
            .accessibilityIdentifier("community-withdraw-button")
        }
    }

    /// What a trail that is not this hiker's own upload offers once their
    /// photographs are on it.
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

    /// A row in the place card's closing list of actions, named for the
    /// state it is in — *Share with the community*, *Waiting for review* —
    /// so what has already been done with this walk is readable without
    /// opening anything.
    private static func shareButtonRow(
        _ appearance: CommunityShareButtonAppearance
    ) -> some View {
        PlaceCardActionLabel(title: appearance.label, systemImage: appearance.symbol)
    }

    /// Spends one request to ask whether this hike's listing is still there.
    ///
    /// The tap that the argument in ``Hike/communityListingID`` leaves room
    /// for: publication stays one-way on its own, and this is the hiker
    /// deciding the badge is worth a request. It exists because dropping
    /// *Share Again* made a stale *published* into a dead end rather than a
    /// cosmetic error — a hike whose listing is gone aims its photographs at
    /// nothing and is refused as a retread if the walk is recorded again.
    ///
    /// ``CommunityPublicationCheck/Liveness/notPublished`` says nothing,
    /// because it can only mean the hike stopped being published while the
    /// request was in flight — deleted, or re-shared from another device — and
    /// the menu that raised this has already been rebuilt around that.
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

    /// *Reset*, and the sentence a refusal gets.
    ///
    /// ``CommunityPublicationCheck/forgetPublication(_:save:)`` puts the two
    /// record names back when the store refuses the save, so a refusal leaves
    /// the hike reading the way it did — and with nothing on screen changed,
    /// the tap just made would look as though it had done nothing at all. It
    /// also answers `false` for a hike that is gone or has nothing left to
    /// forget, as one reset on another device and mirrored in while the alert
    /// was up does, and *Couldn’t reset* would be untrue of that hike. So the
    /// sentence is for a hike that is still here and still has something to
    /// forget, which only a refused save leaves behind.
    private func resetPublication() {
        let reset = CommunityPublicationCheck.forgetPublication(hike, save: Self.resetSave)
        guard !reset, hike.isAttached else { return }
        let publication = CommunityPublicationState(
            submissionID: hike.communitySubmissionID,
            listingID: hike.communityListingID
        )
        guard publication != .notShared else { return }
        // A turn later, deliberately. The alert that asked is still being
        // dismissed, and a presentation requested while it is gets dropped.
        Task { isShowingResetRefusal = true }
    }

    /// The save *Reset* makes. A refused write is not something automation can
    /// ask a disk for, so `--ui-test-refuse-publication-reset` supplies one.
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

    /// The taken-down message is the only one that asks for anything, and it
    /// says what *Reset* costs before it offers it: the removal request needs
    /// record names that this throws away, so a hiker who taps it cannot then
    /// ask for a hike back. It is safe to offer only because there is nothing
    /// left to ask back — that is what the answer above established.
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

    /// What a refused *Reset* says. It names what did not happen and what did
    /// not change, and the way back to it: a new check from the same menu.
    private static var resetRefusalMessage: String {
        String(localized: "Couldn’t save the reset, so nothing changed. Check again from the same menu to retry.")
    }
}

/// What a *still live?* tap came back with, as a screen has to say it.
///
/// ``CommunityPublicationCheck/Liveness`` with a failure added, rather than a
/// fourth case over there: the check throws because it was asked for, and what
/// a throw means to a hiker — *ask again later* — is a fact about this screen
/// and not about the question.
enum CommunityLivenessAnswer: Equatable, Sendable {
    /// The question could not be put at all.
    case failed
    /// A listing still points at this hike's submission.
    case live
    /// None does, and one did once. The only answer that offers an action.
    case takenDown
}
