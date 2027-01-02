//
//  CommunityPhotoShareSheet.swift
//  OpenHikes
//
//  What the publish button opens when the trail is already in the list: the
//  form that puts a hiker's photographs on it, and sends nothing else of the
//  hike.
//
//  - **The trail is named at the top**, the one defence against photographs of
//    another walk.
//  - **The pictures already sent start struck off**, unlike in
//    ``CommunityShareSheet``, where everything is included.
//  - **It never says the photographs are visible**, and it opens on
//    ``CommunityFinishSendingSection`` for a set whose upload is unfinished
//    (``Hike/pendingCommunityPhotoQueueing``), for the reasons in
//    `CommunityShareSheet.swift`.
//

import OpenHikesData
import SwiftData
import SwiftUI

struct CommunityPhotoShareSheet: View {
    let hike: Hike
    /// The trail the photographs go on, as ``CommunityPublishingCheck``
    /// decided.
    let target: CommunityPhotoTarget
    let transport: any CommunityPublishing
    /// Where the photo files are, and so which pictures this device can send.
    var store: HikePhotoStore = .shared

    @AppStorage(SettingsKey.communityAuthorName) private var authorName = ""
    @State private var phase: CommunitySendPhase
    /// The photographs struck off the strip, by id. The ones already sent start
    /// here, because a submission cannot be replaced and a second copy would
    /// stand beside the first. A tap puts one back.
    @State private var excludedPhotoIDs: Set<UUID>
    /// The photograph the full-screen gallery was opened at, while it is
    /// pushed.
    @State private var viewedPhotoID: UUID?
    /// Which of this hike's photographs this device has the files of, once the
    /// disk has been asked.
    @State private var photoFiles: CommunityPhotoFiles = .unasked

    /// - Parameter hike: The walk the photographs came from.
    init(
        hike: Hike,
        target: CommunityPhotoTarget,
        transport: any CommunityPublishing,
        store: HikePhotoStore = .shared
    ) {
        self.hike = hike
        self.target = target
        self.transport = transport
        self.store = store
        // Read here and not in a `.task`, so that the strip never shows for a
        // frame that everything would be sent.
        _excludedPhotoIDs = State(initialValue: CommunityPublisher.alreadySentPhotoIDs(of: hike))
        // Likewise, so that an unfinished set opens on the one thing left to do.
        _phase = State(
            initialValue: hike.pendingCommunityPhotoQueueing == nil ? .editing : .awaitingQueue(nil)
        )
    }

    /// Whether a set sent now would stand beside one already sent, which the
    /// form warns about.
    static func isSecondSet(from hike: Hike) -> Bool {
        CommunityUploadKind.photos.state(of: hike) != .notShared
    }

    /// Finishes the set `hike` still owes, and answers what is struck off after
    /// it: `excluded`, less the set's own pictures that no longer count as sent.
    /// A set that turns out to be gone is offered again, and its pictures were
    /// struck off when the form was built.
    static func finish(
        _ hike: Hike,
        excluding excluded: Set<UUID>,
        transport: any CommunityPublishing
    ) async -> (outcome: CommunitySendOutcome, excluded: Set<UUID>) {
        let owed = hike.pendingCommunityPhotoQueueing
        let listed = hike.sentCommunityPhotos.first { $0.submissionID == owed }?.photoIDs
        let held = listed ?? hike.unansweredPhotoUpload?.photoIDs ?? []
        let outcome = await CommunityUploadQueueing.finish(.photos, hike: hike, transport: transport)
        // Off a hike deleted meanwhile, its photographs cannot be read.
        guard hike.isAttached else { return (outcome, excluded) }
        let released = Set(held).subtracting(CommunityPublisher.alreadySentPhotoIDs(of: hike))
        return (outcome, excluded.subtracting(released))
    }

    /// Whether the trail these are joining is this hike's own listing. Narrower
    /// than ``CommunityPhotoTarget/isYours``, which is also true of a retread
    /// aimed at an earlier hike, while this walk was never published.
    private static func isOwnListing(_ target: CommunityPhotoTarget, of hike: Hike) -> Bool {
        target.isYours && hike.communityListingID == target.listingID
    }

    /// Why the walk itself stays, or `nil` for one that could be shared. Its own
    /// listing is asked about first: published already, a hike that was cut
    /// shorter since is no longer one to measure for sharing.
    static func explanation(for hike: Hike, target: CommunityPhotoTarget, isSpoken: Bool = false) -> String? {
        isOwnListing(target, of: hike)
            ? publishedExplanation
            : reason(for: hike)?.explanation(isSpoken: isSpoken)
    }

    /// How many of this hike's pictures are left out because they were already
    /// sent. Of the ones struck off now, so that the sentence goes when the
    /// hiker puts the last one back.
    private func alreadySentPhotoCount(of offered: [HikePhoto]) -> Int {
        offered.count { $0.hasBeenSentToCommunity && excludedPhotoIDs.contains($0.id) }
    }

    /// The name this contribution is credited to, bounded because a stranger's
    /// screen draws it.
    private var boundedAuthorName: String {
        BoundedText.boundedOrEmpty(authorName, to: .credit)
    }

    var body: some View {
        // Read once for the whole pass and handed down, because it is a sort
        // that looks like a field.
        let offered = CommunityPublisher.shareablePhotos(of: hike)
        let choices = CommunitySharePhotoChoices(
            photos: offered,
            excluding: excludedPhotoIDs,
            files: photoFiles
        )
        // What this send would carry, and what it would leave behind.
        let photos = CommunitySharePhotoTally(
            offered: offered,
            excluding: excludedPhotoIDs,
            files: photoFiles
        )
        NavigationStack {
            Form { formContent(choices: choices, photos: photos) }
                .navigationTitle("Add Photos")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbarContent(photos: photos) }
                .interactiveDismissDisabled(phase.isSending)
                .communitySharePhotoGallery(
                    $viewedPhotoID,
                    choices: choices,
                    excluded: $excludedPhotoIDs,
                    store: store,
                    isSending: phase.isSending
                )
                .findsPhotosOnThisDevice(among: offered, store: store, into: $photoFiles)
        }
    }

    @ViewBuilder
    private func formContent(
        choices: CommunitySharePhotoChoices,
        photos: CommunitySharePhotoTally
    ) -> some View {
        switch phase {
        case .sent:
            sentSection
        case .awaitingQueue, .finishing:
            finishSection
        default:
            targetSection
            contentsSection(choices: choices, photos: photos)
            if Self.isSecondSet(from: hike) {
                duplicateSection
            }
            nameSection
            reviewSection
            if case .failed(let failure) = phase {
                failureSection(failure)
            }
        }
    }
}

// MARK: - Sections

private extension CommunityPhotoShareSheet {
    /// Which trail these are going on, and why the walk itself is not.
    var targetSection: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(target.title)
                        .font(.callout.weight(.medium))
                    Text(Self.destination(target))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: target.isCurated ? "map" : "person.2")
                    .foregroundStyle(.tint)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("community-photos-target")
        } header: {
            Text("Adding to")
        } footer: {
            if let explanation = Self.explanation(for: hike, target: target) {
                Text(explanation)
                    .accessibilityLabel(Self.explanation(for: hike, target: target, isSpoken: true) ?? explanation)
                    .accessibilityIdentifier("community-photos-reason")
            }
        }
    }

    /// What is going, and what is not.
    func contentsSection(choices: CommunitySharePhotoChoices, photos: CommunitySharePhotoTally) -> some View {
        let alreadySent = alreadySentPhotoCount(of: choices.photos)
        return Section {
            CommunitySendPhotoCountRow(
                count: photos.count,
                identifier: "community-photos-count"
            )
            CommunitySharePhotoStrip(
                choices: choices,
                excluded: $excludedPhotoIDs,
                store: store,
                isSending: phase.isSending,
                onView: { viewedPhotoID = $0 }
            )
            if alreadySent > 0 {
                Text(Self.alreadySent(count: alreadySent))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("community-photos-already-sent")
            }
            if photos.unsendableCount > 0 {
                Text(CommunitySharePhotoTally.onAnotherDevice(count: photos.unsendableCount))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("community-photos-unsendable")
            }
        } header: {
            Text("What gets added")
        } footer: {
            Text(
                CommunityPhotoDisclosure.text(
                    photoCount: photos.count,
                    trailTitle: target.title
                )
            )
        }
    }

    /// Shown only when photographs from this hike have already been sent. A
    /// warning and not a refusal: a second set stands beside the first, which
    /// is how today's pictures join a trail somebody added to in the spring.
    var duplicateSection: some View {
        Section {
            CommunityFootnoteLabel(
                text: Text(
                    """
                    You’ve already added photos from this hike. Sending again adds a second \
                    set rather than replacing the first. To remove the first, ask from this \
                    hike’s screen.
                    """
                ),
                systemImage: "exclamationmark.triangle",
                tint: AnyShapeStyle(.orange),
                identifier: "community-photos-duplicate"
            )
        }
    }

    /// What the photographs are credited to: the same setting a hike is shared
    /// under, so that nobody is two people by accident.
    var nameSection: some View {
        CommunityCreditSection(
            authorName: $authorName,
            footer: "Shown publicly beside your photos, so others can tell them apart. You can leave it blank.",
            identifier: "community-photos-author-field",
            phase: phase
        )
    }

    /// That a person looks at these first, and what sending them agrees to.
    var reviewSection: some View {
        CommunityTermsSection(
            reviewNotice: Text("Every photo is checked by a person before anyone else can see it."),
            agreement: Text("By adding photos, you agree to the Terms & Conditions."),
            termsIdentifier: "community-photos-terms-link"
        ) {
            Text("""
            Add photos you took yourself, on this trail. A photo taken at your \
            front door shows where you live.
            """)
        }
    }

    func failureSection(_ failure: CommunityFailure) -> some View {
        CommunityFailureNotice(failure: failure, identifier: "community-photos-failure")
    }

    var sentSection: some View {
        CommunitySentSection(
            detail: "They’ll appear on this trail once they’ve been checked.",
            identifier: "community-photos-sent"
        )
    }

    /// What replaces the form for photographs whose upload is unfinished.
    var finishSection: some View {
        CommunityFinishSendingSection(
            phase: phase,
            detail: """
            Your photos didn’t finish sending, so they won’t appear on this trail yet. \
            Finishing checks that they were uploaded and asks for their review, without \
            uploading them again.
            """,
            identifiers: .init(
                outcome: "community-photos-unfinished",
                failure: "community-photos-unfinished-failure",
                button: "community-photos-finish"
            ),
            finish: finishSending
        )
    }

    func toolbarContent(photos: CommunitySharePhotoTally) -> some ToolbarContent {
        CommunitySendToolbar(
            phase: phase,
            confirmIdentifier: "community-photos-confirm",
            // The floor ``CommunityPhotoPublisher`` refuses below, and no send
            // while the disk has not answered.
            canConfirm: photos.hasSomethingToSend && photos.hasCounted,
            offersConfirmation: true,
            beforeCancel: nil,
            confirm: { send() }
        )
    }
}

// MARK: - Sending

private extension CommunityPhotoShareSheet {
    func send() {
        phase = .sending
        Task {
            let outcome = await CommunityPhotoPublisher.contribute(
                hike,
                to: target,
                authorName: boundedAuthorName,
                transport: transport,
                excludingPhotos: excludedPhotoIDs,
                store: store
            )
            phase = CommunitySendPhase(outcome)
        }
    }

    /// Finishes what an earlier attempt left undone, and uploads nothing.
    func finishSending() {
        phase = .finishing
        Task {
            let finished = await Self.finish(hike, excluding: excludedPhotoIDs, transport: transport)
            excludedPhotoIDs = finished.excluded
            phase = CommunitySendPhase(finished.outcome)
        }
    }
}

// MARK: - What the screen says

private extension CommunityPhotoShareSheet {
    /// Where the photographs are going, in one line under the trail's name.
    static func destination(_ target: CommunityPhotoTarget) -> String {
        if target.isCurated {
            return String(localized: "A trail from OpenStreetMap, which has no photos of its own.")
        }
        if target.isYours {
            return String(localized: "Your own hike, already live for other hikers.")
        }
        guard let author = target.authorName else {
            return String(localized: "A trail already in the community list.")
        }
        return String(localized: "Shared by \(author).")
    }

    /// Why the walk itself stays, for a hike of the hiker's own listing. No
    /// ``CommunityPublishingEligibility/Reason`` says it.
    static var publishedExplanation: String {
        String(
            localized: """
            You’ve already published this hike. Its route, name and notes stay as \
            they are, and these photos are added to it.
            """
        )
    }

    /// What to say about the pictures a previous send already carried.
    static func alreadySent(count: Int) -> String {
        String(
            localized: """
            \(count) photos have already been sent from this hike, so they’re \
            left out. Tap one to send it again anyway.
            """
        )
    }

    /// Why the route is staying behind, worked out from the hike as the button
    /// that opened this screen did.
    static func reason(for hike: Hike) -> CommunityPublishingEligibility.Reason? {
        CommunityPublishingEligibility.of(
            importedFromListingID: hike.importedFromListingID,
            importedAuthorName: hike.importedAuthorName,
            distanceMeters: hike.distanceMeters,
            title: hike.displayTitle
        ).reason
    }
}

// MARK: - What the footer promises

/// The sentence under *What gets added*. A field added to
/// ``CommunityPhotoDraft`` has to be said here.
nonisolated enum CommunityPhotoDisclosure {
    static func text(photoCount: Int, trailTitle: String) -> String {
        guard photoCount > 0 else {
            return String(
                localized: """
                Nothing yet. Add photos to this hike and they can go on \(trailTitle) \
                for other hikers to see.
                """
            )
        }
        let photos = String(
            localized: """
            \(photoCount) photos go on \(trailTitle), each with the spot on the \
            trail and the time it was taken at
            """
        )
        return String(
            localized: """
            \(photos) — resized before sending, with camera details and original \
            location data removed. Your route, your notes and this hike’s name stay \
            on your device.
            """
        )
    }
}
