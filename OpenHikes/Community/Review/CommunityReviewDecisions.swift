//
//  CommunityReviewDecisions.swift
//  OpenHikes
//
//  What both review screens run on: what has arrived, what the reviewer has
//  struck off, and the load, publish and decline between those states.
//
//  **Every method takes its operation at the call.** A closure kept from when
//  the screen was built would publish the title as it was then and lose a
//  reviewer's correction.
//
//  ``SheetPresentation`` holds one for as long as the queue row's route is on
//  the stack (see `CommunityHikeReviewSession.swift`).
//

import CoreLocation
import Foundation
import OpenHikesShared
import SwiftUI

/// What a review screen needs from the thing it is deciding about: its
/// photographs, which ``CommunityHikeDetail`` and
/// ``CommunityPhotoContribution`` both have.
nonisolated protocol CommunityReviewSubject: Sendable {
    /// Which upload it arrived as.
    static var uploadKind: CommunityUploadKind { get }
    /// Where each downloaded photograph was taken, in ``photoFileURLs`` order.
    var photoPins: [CommunityPhotoPin] { get }
    /// The downloaded copies, owned by the screen that asked for them.
    var photoFileURLs: [URL] { get }
    /// How many the record carries (``hasEveryPhoto``).
    var photosOnRecord: Int { get }
    /// Who these photographs belong to, or `nil` when they are the hike
    /// author's own.
    var galleryAttribution: CommunityPhotoAttribution? { get }
}

/// **A pin says which photograph was taken where, and the index is all that
/// backs it.** So the two arrays are checked against each other first, and a
/// subject whose arrays disagree draws no pins.
nonisolated extension CommunityReviewSubject {
    /// Whether the pins still describe the pictures. Asked of each set alone,
    /// so that one with wrong pins does not cost the others theirs.
    ///
    /// The transport builds both arrays from the same files. The check stays
    /// because nothing later could notice a photograph at another's place.
    var isConsistent: Bool {
        photoPins.count == photoFileURLs.count
    }

    /// Whether every photograph on the record reached this device. A rewrite is
    /// built from the copies here, so without this it would delete a missing
    /// one for good, undecided.
    var hasEveryPhoto: Bool {
        isConsistent && photoFileURLs.count == photosOnRecord
    }

    /// The photographs at `indexes`, each with its pin, in the order they
    /// arrived in, because they are written back as two fields that pair by
    /// position.
    ///
    /// Empty when the two arrays disagree, since this answer is uploaded.
    func keptPhotos(at indexes: Set<Int>) -> [CommunityKeptPhoto] {
        guard isConsistent else { return [] }
        return indexes.sorted().compactMap { index in
            guard photoFileURLs.indices.contains(index) else { return nil }
            return CommunityKeptPhoto(pin: photoPins[index], fileURL: photoFileURLs[index])
        }
    }

    /// The photographs that know where they were taken, ready for the map.
    ///
    /// - Parameter offset: Where this set starts in the merged gallery, so that
    ///   a pin and a gallery page agree
    ///   (``CommunityHikeDetail/galleryPhotos``).
    func previewPhotos(startingAt offset: Int) -> [CommunityPreviewPhoto] {
        guard isConsistent else { return [] }
        return zip(photoPins, photoFileURLs).enumerated().compactMap { index, pair in
            guard let coordinate = pair.0.coordinate else { return nil }
            return CommunityPreviewPhoto(
                index: offset + index,
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                capturedAt: pair.0.capturedAt,
                fileURL: pair.1
            )
        }
    }

    /// Every downloaded photograph of this set, in the order the strip draws
    /// them. A set whose arrays disagree loses the places and not the pictures.
    func galleryPhotos(startingAt offset: Int) -> [CommunityGalleryPhoto] {
        let pinned = isConsistent
        return photoFileURLs.enumerated().map { index, url in
            CommunityGalleryPhoto(
                index: offset + index,
                pin: pinned ? photoPins[index] : nil,
                fileURL: url,
                contribution: galleryAttribution
            )
        }
    }
}

@MainActor
@Observable
final class CommunityReviewDecisions<Subject: CommunityReviewSubject>: SheetSession {
    enum Phase {
        case loading
        case loaded(Subject)
        case failed(CommunityFailure)
    }

    private(set) var phase: Phase = .loading
    /// Which photographs the reviewer has struck off, by their index in the
    /// downloaded set, which pairs a photograph with its pin and its asset.
    /// Nothing has happened to any of them until Publish.
    private(set) var removedPhotos: Set<Int> = []
    /// Whether a rewrite was sent, after which the record may hold fewer
    /// photographs than were downloaded.
    @ObservationIgnored private var hasRewritten = false
    var isConfirmingDecline = false

    /// The queue the row is in, which outlives this review.
    let queue: CommunityReviewQueue
    private let submissionID: String
    /// What the reviewer's list calls it (``CommunityUploadKind/reviewTitle(_:)``).
    private let name: String

    /// Where the downloads for this visit go. One a visit, because each visit
    /// deletes its own.
    let staging: URL

    private var loadTask: Task<Void, Never>?
    /// The publish or decline in flight, kept so that ``end()`` can wait for
    /// it: a publish uploads the kept photographs from ``staging``.
    private var decisionTask: Task<Void, Never>?
    /// Whether the route has left the path. Nothing starts after it has.
    @ObservationIgnored private(set) var hasEnded = false

    init(submissionID: String, listing: CommunityListing, queue: CommunityReviewQueue) {
        self.submissionID = submissionID
        self.queue = queue
        name = listing.title
        staging = CommunityStaging.previewDirectory(of: listing, in: UUID())
    }

    /// Whether the thing being decided about has actually arrived.
    var hasLoaded: Bool {
        if case .loaded = phase { return true }
        return false
    }

    /// The subject, once there is one.
    var subject: Subject? {
        if case .loaded(let subject) = phase { return subject }
        return nil
    }

    /// How many photographs would go, counted from what arrived.
    var keptPhotoCount: Int { (subject?.photoFileURLs.count ?? 0) - removedPhotos.count }

    /// Whether a publish or a decline is on its way.
    var isDeciding: Bool { queue.isDeciding(submissionID) }

    /// Loaded and not already deciding. Each screen adds its own condition.
    var canDecide: Bool { hasLoaded && !isDeciding }

    // MARK: - Arriving and leaving

    /// Downloads the subject, then tells the map what is on screen, unless the
    /// download has started already.
    ///
    /// Every screen that comes up for this review asks, one built by a turn of
    /// the phone included, and one that finds the download finished puts what
    /// arrived back on the map. A load that failed stays failed until
    /// ``retry(loading:thenShowing:)``.
    func begin(
        loading download: @escaping @Sendable (URL) async throws -> Subject,
        thenShowing show: @escaping (Subject) -> Void
    ) {
        if case .loaded(let subject) = phase { show(subject) }
        guard loadTask == nil, !hasEnded else { return }
        loadTask = Task { await load(download, then: show) }
    }

    /// The route has left the path: cancels the load, and deletes the downloads
    /// once nothing is using them. ``SheetPresentation`` calls it, because the
    /// screen also goes when the phone is turned.
    func end() {
        guard !hasEnded else { return }
        hasEnded = true
        loadTask?.cancel()
        CommunityHikeView.discardDownloads(at: staging, after: [loadTask, decisionTask])
    }

    private func load(
        _ download: @Sendable (URL) async throws -> Subject,
        then show: (Subject) -> Void
    ) async {
        guard case .loading = phase else { return }
        CommunityStaging.sweep()
        do {
            let arrived = try await download(staging)
            try Task.checkCancellation()
            phase = .loaded(arrived)
            show(arrived)
        } catch is CancellationError {
            // The review has ended, so there is nobody to tell.
            return
        } catch {
            phase = .failed(CommunityFailure(error))
        }
    }

    /// Back to `.loading`, for a *Try Again* on a failed load.
    func retry(
        loading download: @escaping @Sendable (URL) async throws -> Subject,
        thenShowing show: @escaping (Subject) -> Void
    ) {
        guard !hasEnded else { return }
        loadTask = nil
        phase = .loading
        begin(loading: download, thenShowing: show)
    }

    // MARK: - Deciding

    /// Strikes a photograph off, or puts it back, and tells the map, so that
    /// the pins and the strip describe the same set.
    func toggleRemoval(of index: Int, thenShowing show: (Subject) -> Void) {
        if removedPhotos.contains(index) {
            removedPhotos.remove(index)
        } else {
            removedPhotos.insert(index)
        }
        guard case .loaded(let subject) = phase else { return }
        show(subject)
    }

    /// The photographs of `subject` that are still going, for the pins on the
    /// map. Numbered from zero, as ``removedPhotos`` is.
    func keptPreviewPhotos(of subject: Subject) -> [CommunityPreviewPhoto] {
        subject.previewPhotos(startingAt: 0).filter { !removedPhotos.contains($0.index) }
    }

    /// Runs a decision, and reports it. Never while another about the same
    /// submission is on its way (``CommunityReviewQueue/beginDecision(about:)``).
    ///
    /// A throw leaves the review as it was, though perhaps not the submission
    /// (``publishedPhotoCount(of:rewritingWith:)``). Trying again is safe: a
    /// decision whose answer was lost is found and not made twice
    /// (``CommunityPublishing/publish(_:reviewed:)``).
    ///
    /// The reviewer may have gone back while it was out. The queue is told
    /// either way, of a failure too (``CommunityReviewQueue/outcomes``), and
    /// the screens are left only while this review is one of them.
    ///
    /// - Parameters:
    ///   - leave: Pops the review's screen.
    ///   - remainsPushed: Whether the review's route is on the stack, asked as
    ///     the decision lands.
    ///   - forget: Takes the row out of the queue.
    func decide(
        leaving leave: @escaping () -> Void,
        ifStill remainsPushed: @escaping () -> Bool,
        _ work: @escaping @MainActor () async throws -> Void,
        thenForgetting forget: @escaping () -> Void
    ) {
        guard queue.beginDecision(about: submissionID) else { return }
        decisionTask = Task { @MainActor in
            defer { queue.endDecision(about: submissionID) }
            do {
                try await work()
            } catch {
                let failure = CommunityFailure(error)
                // Another reviewer has decided it, so the row goes, and the
                // screen stays to say so. Were it still there, the queue's next
                // read would bring the row back.
                if failure == .noLongerAvailable { forget() }
                queue.keep(CommunityReviewOutcome(
                    kind: Subject.uploadKind,
                    submissionID: submissionID,
                    name: name,
                    ending: .undecided,
                    failure: failure
                ))
                // Here, where both decisions pass, because the haptic is for
                // the answer and not for the tap.
                HapticMoment.outcomeFailed.play()
                return
            }
            HapticMoment.outcomeSucceeded.play()
            forget()
            if remainsPushed() { leave() }
        }
    }

    /// How many photographs the published record may claim, having first
    /// rewritten the submission if the reviewer took any out, now or in an
    /// attempt that failed.
    ///
    /// Without a rewrite that is what the record has and never what arrived, or
    /// the row would promise fewer photographs than the hike opens with.
    ///
    /// The rewrite comes before the published record is saved, because until
    /// there is one only a reviewer can reach the submission. A save whose
    /// answer was lost may have left one, and the next publish corrects its
    /// count.
    func publishedPhotoCount(
        of subject: Subject,
        rewritingWith keepOnly: ([CommunityKeptPhoto], URL) async throws -> Void
    ) async throws -> Int {
        guard subject.hasEveryPhoto, hasRewritten || !removedPhotos.isEmpty else {
            return subject.photosOnRecord
        }
        let kept = subject.keptPhotos(at: Set(subject.photoFileURLs.indices).subtracting(removedPhotos))
        // Before the request, whose answer can be lost.
        hasRewritten = true
        try await keepOnly(kept, staging)
        return kept.count
    }
}
