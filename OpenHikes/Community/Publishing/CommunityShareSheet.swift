//
//  CommunityShareSheet.swift
//  OpenHikes
//
//  What the share button opens: the form where a hiker decides to make a
//  private walk public. It says what goes, what happens next and under which
//  name.
//
//  - **It never says the hike is visible.** An upload waits for a person, so
//    the success state says *sent*. Whether it was published is
//    ``CommunityUploadCheck``'s question, on the hike's own screen.
//  - **The title and the notes are committed to the hike before the upload**,
//    which reads them off it.
//  - **A hike whose upload is unfinished opens on**
//    ``CommunityFinishSendingSection``, on a later launch too
//    (``Hike/pendingCommunityQueueing``). The fields drawn again would offer a
//    second upload (see `CommunityQueueing.swift`).
//

import Foundation
import OpenHikesData
import SwiftData
import SwiftUI

struct CommunityShareSheet: View {
    /// What an answer about the line is good for.
    private struct LineState: Equatable {
        let revision: Int
        let isOwed: Bool
    }

    let hike: Hike
    /// The hike's line, as the screen under this one read it, so that neither
    /// counting nor sending it decodes it on the main actor.
    let line: ShownLine
    let transport: any CommunityPublishing
    /// Where the photo files are, and so which pictures this device can send.
    var store: HikePhotoStore = .shared

    @Environment(\.modelContext) private var modelContext
    @AppStorage(SettingsKey.communityAuthorName) private var authorName = ""
    @State private var phase: CommunitySendPhase
    /// What the hiker has written about this walk, held here until
    /// ``commitNotes()``, because a `@Model`'s property is a store write on
    /// every keystroke.
    @State private var notes: CommunityShareField
    /// What the hike will be called, held as ``notes`` is. It renames the hike
    /// itself and not only the shared copy (``commitTitle()``).
    @State private var title: CommunityShareField
    /// The photographs struck off the strip, by id: the list is worked out
    /// again on every pass, so an index would follow whatever moved into it.
    @State private var excludedPhotoIDs: Set<UUID> = []
    /// The photograph the full-screen gallery was opened at, while it is
    /// pushed.
    @State private var viewedPhotoID: UUID?
    /// Which of this hike's photographs this device has the files of, once the
    /// disk has been asked.
    @State private var photoFiles: CommunityPhotoFiles = .unasked
    /// Whether this hike may be published, or `nil` until the library has
    /// answered. The Share button waits for it, and goes on waiting when the
    /// library could not be asked, until the form is opened again or the line
    /// moves.
    @State private var eligibility: CommunityPublishingEligibility?
    /// The line ``eligibility`` is the answer for.
    @State private var eligibleLine: LineState?
    /// The trail this hike's photographs would go on instead, once the hiker
    /// has asked for that. Only ever set from
    /// ``CommunityPublishingEligibility/photoTarget``.
    @State private var contributionTarget: CommunityPhotoTarget?

    init(hike: Hike, line: ShownLine, transport: any CommunityPublishing, store: HikePhotoStore = .shared) {
        self.hike = hike
        self.line = line
        self.transport = transport
        self.store = store
        // SwiftUI takes these once, for the life of the form. Read again when it
        // comes back from under a photograph, they would replace what was typed.
        _notes = State(initialValue: CommunityShareField(hike.trackDescription ?? ""))
        _title = State(initialValue: CommunityShareField(hike.displayTitle))
        // Read here and not in a `.task`, so that an unfinished upload never shows
        // the form for a frame and offers to send it all again.
        _phase = State(initialValue: hike.pendingCommunityQueueing == nil ? .editing : .awaitingQueue(nil))
    }

    /// The name this share is published under, bounded because every other
    /// hiker's list draws it.
    private var boundedAuthorName: String {
        BoundedText.boundedOrEmpty(authorName, to: .credit)
    }

    /// The description this share would publish, read off the field, so that
    /// the sentence under the form describes what is in the box. A GPX file can
    /// have brought text the hiker has never seen, and this is where they find
    /// it.
    private var sharedDescription: String? {
        CommunityShareDisclosure.notes(from: notes.text)
    }

    /// Which sections are up, by ``phase`` and ``eligibility``.
    ///
    /// - Parameter choices: The strip's photographs and which of them go, as
    ///   `body` worked them out for this pass.
    @ViewBuilder
    private func formContent(choices: CommunitySharePhotoChoices) -> some View {
        switch phase {
        case .sent:
            sentSection
        case .awaitingQueue, .finishing:
            // In place of the form, whose fields were already sent.
            finishSection
        default:
            // A refusal replaces the form. What was typed before it landed
            // still reaches the hike on the way out.
            if let reason = eligibility?.reason {
                refusalSection(reason)
                if let target = eligibility?.photoTarget {
                    contributeSection(target)
                }
            } else {
                contentsSection(choices: choices)
                nameSection
                reviewSection
                if case .failed(let failure) = phase {
                    failureSection(failure)
                }
            }
        }
    }

    /// The form, with the full-screen gallery its photo strip opens.
    private func form(choices: CommunitySharePhotoChoices) -> some View {
        Form { formContent(choices: choices) }
            .communitySharePhotoGallery(
                $viewedPhotoID,
                choices: choices,
                excluded: $excludedPhotoIDs,
                store: store,
                isSending: phase.isSending
            )
    }

    var body: some View {
        // Read once for the whole pass and handed down, because it is a sort
        // that looks like a field, and every keystroke in the notes is a pass.
        let offered = CommunityPublisher.shareablePhotos(of: hike)
        let choices = CommunitySharePhotoChoices(
            photos: offered,
            excluding: excludedPhotoIDs,
            files: photoFiles
        )
        NavigationStack {
            form(choices: choices)
            .navigationTitle("Share Hike")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbarContent }
            .interactiveDismissDisabled(phase.isSending)
            .onDisappear(perform: commitChanges)
            // Over this sheet, so that backing out returns to the explanation.
            .sheet(item: $contributionTarget) { target in
                CommunityPhotoShareSheet(
                    hike: hike,
                    target: target,
                    transport: transport,
                    store: store
                )
            }
            .findsPhotosOnThisDevice(among: offered, store: store, into: $photoFiles)
            // Asked here, because the retread rule needs a fetch and a pass
            // over every route already sent, which the hike's own screen cannot
            // afford. Asked again about a new line, and once a line that was
            // owed has been read: the answer has to be of the line that is sent.
            .task(id: lineState) {
                let asked = lineState
                let answer = await CommunityPublishingCheck.eligibility(of: hike, in: modelContext)
                guard !Task.isCancelled else { return }
                (eligibility, eligibleLine) = (answer, asked)
            }
        }
    }
}

// MARK: - Sections

private extension CommunityShareSheet {
    private var lineState: LineState { LineState(revision: line.revision, isOwed: line.isOwed) }

    /// What gets shared, with the strip and the count beneath it.
    func contentsSection(choices: CommunitySharePhotoChoices) -> some View {
        let photos = CommunitySharePhotoTally(
            offered: choices.photos,
            excluding: excludedPhotoIDs,
            files: photoFiles
        )
        return Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Title")
                TextField("What was this hike?", text: $title.text)
                    .follows({ hike.displayTitle }, in: $title, isSending: phase.isSending)
                    .disabled(phase.isSending)
                    .accessibilityLabel("Hike title")
                    .accessibilityIdentifier("community-share-title")
            }
            LabeledContent("Route") {
                Text(hike.subtitle)
                    .accessibilityLabel(hike.spokenSubtitle)
            }
            // Always drawn, so that a walk with no notes invites some.
            VStack(alignment: .leading, spacing: 4) {
                Text("Notes")
                TextField(
                    "What was this hike like?",
                    text: $notes.text,
                    axis: .vertical
                )
                .follows({ hike.trackDescription ?? "" }, in: $notes, isSending: phase.isSending)
                .lineLimit(3...8)
                .disabled(phase.isSending)
                .accessibilityLabel("Notes about this hike")
                .accessibilityIdentifier("community-share-notes")
            }
            CommunitySendPhotoCountRow(
                count: photos.count,
                identifier: "community-share-photo-count"
            )
            photoPicker(choices: choices)
            if photos.unsendableCount > 0 {
                // Beside the count it explains, which is smaller than the strip
                // on the hike's screen.
                CommunityFootnoteLabel(
                    text: Text(CommunitySharePhotoTally.onAnotherDevice(count: photos.unsendableCount)),
                    systemImage: "icloud.slash",
                    tint: AnyShapeStyle(.secondary),
                    identifier: "community-share-photos-elsewhere"
                )
            }
        } header: {
            Text("What gets shared")
        } footer: {
            // It has to be complete: the text is held to what is uploaded by
            // `CommunityShareDisclosureTests`.
            Text(
                CommunityShareDisclosure.text(
                    hasNotes: sharedDescription != nil,
                    photoCount: photos.count,
                    placeCount: hike.isAttached ? hike.trailPoints?.count ?? 0 : 0
                )
            )
        }
    }

    /// The hike's photographs, each one a tap away from being left out.
    func photoPicker(choices: CommunitySharePhotoChoices) -> some View {
        CommunitySharePhotoStrip(
            choices: choices,
            excluded: $excludedPhotoIDs,
            store: store,
            isSending: phase.isSending,
            onView: { viewedPhotoID = $0 }
        )
    }

    /// What the hike is credited to: the same setting the contribution form
    /// asks for, so that nobody is two people by accident.
    var nameSection: some View {
        CommunityCreditSection(
            authorName: $authorName,
            footer: """
            Shown publicly next to your hike. It doesn’t have to be your real name, and you can \
            leave it blank.
            """,
            identifier: "community-author-field",
            phase: phase
        )
    }

    /// What a hiker should know before the Share button: that a person looks at
    /// this first, and the terms they agree to by sending it.
    var reviewSection: some View {
        CommunityTermsSection(
            reviewNotice: Text("Every community hike is checked by a person before anyone else can see it."),
            agreement: Text("By sharing, you agree to the Terms & Conditions."),
            termsIdentifier: "community-terms-link"
        ) {
            // What the list is for, which no program can check and a reviewer
            // decides.
            Text("""
            Community hikes are ones worth someone else’s day out — a whole route, \
            hiked by you, that isn’t already on the list.
            """)
            Text("""
            Share only a route, photos and notes that are yours to publish. A hike that \
            starts at your front door shows where you live.
            """)
        }
    }

    /// Why this hike is not going anywhere, in place of the form. A warning and
    /// not an error: nothing has gone wrong.
    func refusalSection(_ reason: CommunityPublishingEligibility.Reason) -> some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(reason.title)
                        .font(.callout.weight(.medium))
                    Text(reason.explanation())
                        .accessibilityLabel(reason.explanation(isSpoken: true))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "person.2.slash")
                    .foregroundStyle(.orange)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("community-share-refusal")
        }
    }

    /// The offer to add photographs to a trail that is already in the list.
    /// This is the only way to it for a hike that retraces one this hiker
    /// published, because only this screen makes the fetch that finds that out.
    func contributeSection(_ target: CommunityPhotoTarget) -> some View {
        Section {
            Button {
                contributionTarget = target
            } label: {
                Label("Add Your Photos Instead", systemImage: "photo.badge.plus")
            }
            .accessibilityIdentifier("community-share-contribute")
        } footer: {
            Text("\(target.title) is already in the list. Your photos can go on it, and a person checks them first.")
        }
    }

    func failureSection(_ failure: CommunityFailure) -> some View {
        CommunityFailureNotice(failure: failure, identifier: "community-share-failure")
    }

    var sentSection: some View {
        CommunitySentSection(
            detail: "It’ll appear for other hikers once it’s been checked.",
            identifier: "community-share-sent"
        )
    }

    /// What replaces the form for a hike whose upload is unfinished.
    var finishSection: some View {
        CommunityFinishSendingSection(
            phase: phase,
            detail: """
            Your hike didn’t finish sending, so other hikers can’t see it yet. Finishing \
            checks that it was uploaded and asks for its review, without uploading it again.
            """,
            identifiers: .init(
                outcome: "community-share-unfinished",
                failure: "community-share-unfinished-failure",
                button: "community-share-finish"
            ),
            finish: finishSending
        )
    }

    var toolbarContent: some ToolbarContent {
        CommunitySendToolbar(
            phase: phase,
            confirmIdentifier: "community-share-confirm",
            // The floor ``CommunityPublisher`` refuses below, and no send while
            // the line is owed or the eligibility is not known.
            canConfirm: line.pointCount >= 2 && line.lineToHandOn != nil
                && eligibility != nil && eligibleLine == lineState,
            offersConfirmation: eligibility?.reason == nil,
            // Here as well as in `onDisappear`, which does not always run when
            // a sheet is dismissed.
            beforeCancel: commitChanges,
            confirm: share
        )
    }
}

// MARK: - Sharing

private extension CommunityShareSheet {
    func share() {
        // The tap can come just as the line turns out to be owed, and without
        // one the hike's own would be sent.
        guard let sent = line.lineToHandOn else { return }
        // Before the upload, which reads both off the hike. Both, changed or
        // not: what goes up is what the form shows.
        commitNotes()
        commitTitle()
        phase = .sending
        Task {
            let outcome = await CommunityPublisher.share(
                hike,
                authorName: boundedAuthorName,
                transport: transport,
                excludingPhotos: excludedPhotoIDs,
                store: store,
                line: sent
            )
            phase = CommunitySendPhase(outcome)
        }
    }

    /// Sends the one write an earlier attempt left undone, and nothing else.
    func finishSending() {
        phase = .finishing
        Task {
            let outcome = await CommunityUploadQueueing.finish(.route, hike: hike, transport: transport)
            phase = CommunitySendPhase(outcome)
        }
    }

    /// Puts what the hiker changed on the hike, on the way out of the form. A
    /// field left alone can be older than the hike, which another device can
    /// have changed since. May be repeated.
    ///
    /// Not for a hike deleted meanwhile, which closes the form.
    func commitChanges() {
        guard hike.isAttached else { return }
        if notes.isChanged { commitNotes() }
        if title.isChanged { commitTitle() }
    }

    /// Renames the hike, if the field says something the hike does not
    /// (``HikeTitleEdit``). Untouched text must not become a custom name that
    /// only matches the title, and an emptied field goes back to what the hike
    /// was called.
    func commitTitle() {
        if case .renamed(let name) = HikeTitleEdit.of(title.text, against: hike.displayTitle) {
            hike.customName = name
        }
        title.wasCommitted()
    }

    /// Puts the notes on the hike, bounded. Clearing the box clears the
    /// description.
    func commitNotes() {
        let bounded = BoundedText.bounded(notes.text, to: .notes)
        // SwiftData mirrors this column, so a change to nothing would be a
        // sync.
        if hike.trackDescription != bounded { hike.trackDescription = bounded }
        notes.wasCommitted()
    }
}

// MARK: - What the footer promises

/// The sentence under *What gets shared*. A field added to
/// ``CommunitySubmissionDraft`` has to be said here.
nonisolated enum CommunityShareDisclosure {
    /// The description a share would publish, or `nil` when it is absent or
    /// blank, for the row and the sentence alike.
    static func notes(from trackDescription: String?) -> String? {
        guard let notes = trackDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
              !notes.isEmpty
        else { return nil }
        return notes
    }

    /// - Parameters:
    ///   - hasNotes: Whether the hike has a description to publish.
    ///   - photoCount: How many photographs this share would carry, already
    ///     capped at ``CommunityPublisher/maximumPhotos``.
    ///   - placeCount: How many places are marked along the route. All go.
    static func text(hasNotes: Bool, photoCount: Int, placeCount: Int = 0) -> String {
        var sentences = [
            String(localized: """
            Your route — each point on it with the time you reached it — \
            its name, its length and the date you hiked it.
            """),
        ]
        if hasNotes {
            sentences.append(String(localized: "The notes above go with it."))
        }
        if placeCount > 0 {
            // Names and notes as well as positions: they are text the hiker
            // wrote, shown to strangers.
            sentences.append(String(localized: """
                The \(placeCount) places marked along it go too, each with its name, kind and note.
                """))
        }
        if photoCount > 0 {
            // The time as well as the place, because a pin carries both. The
            // re-encode that strips the camera's data never reaches the pins.
            let photos = String(localized: """
                \(photoCount) photos go with it, each with the spot on the trail \
                and the time it was taken at
                """)
            sentences.append(
                String(localized: """
                \(photos) — resized before sending, with camera details and original \
                location data removed.
                """)
            )
        }
        sentences.append(String(localized: "Nothing else from this hike."))
        return sentences.joined(separator: " ")
    }
}
