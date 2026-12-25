//
//  CommunityReviewQueue.swift
//  OpenHikes
//
//  What a reviewer has left to look at. For everybody else it stays empty and
//  is never drawn.
//
//  - **Asking is the permission check.** The server lets only the `reviewer`
//    role read the queue, and ``isReviewer`` is its last answer, never a claim:
//    every action it offers is refused to anybody else.
//  - **One answer a launch**, asked for when the *Community* tab is selected,
//    because almost every launch is a hiker with no queue. An answer is rows,
//    the refusal, or a device with no account. Any other failure answered
//    nothing, and a later selection asks again, no sooner than ``retryDelay``
//    after it. A decision spends the answer (``forget(_:)``).
//  - **A failed read draws nothing** and goes to the log: every hiker's app
//    asks this, and most have no idea what a review queue is.
//  - **A failed action is kept in ``outcomes``** until it is read or finished,
//    because its answer can come after the screen that asked has gone.
//

import Foundation
import OpenHikesShared
import os

/// The submissions waiting for a person.
@MainActor
@Observable
final class CommunityReviewQueue {
    /// What is waiting for a person.
    private(set) var waiting = CommunityReviewBatch()

    /// Contributions this reviewer has taken down since the app launched.
    ///
    /// Kept here because the trail behind the gallery was downloaded before the
    /// delete and is not fetched again (``CommunityHikeView/visible(_:)``). The
    /// next open will not return them.
    private(set) var takenDownContributions: Set<String> = []

    /// The submissions a decision is on its way about, by record name, which
    /// no two submissions of either kind share. A takedown is one too.
    ///
    /// Here because the reviewer can leave the review while a publish is out.
    /// A decline or a takedown sent meanwhile could leave a listing whose
    /// submission is deleted.
    private var deciding: Set<String> = []

    /// What the reviewer has yet to read or to finish, the oldest first and one
    /// for each submission: a later answer about it says how things stand now.
    ///
    /// An unfinished takedown stays until its submission is deleted, or decided
    /// again from the queue's row. In memory alone, so a relaunch loses it.
    private(set) var outcomes: [CommunityReviewOutcome] = []

    /// Whether a request is in flight, to keep a second one from starting.
    /// Nothing draws it.
    private(set) var isLoading = false

    /// Whether the server let this account read the queue. Apart from
    /// ``waiting``, because a reviewer with an empty queue is still a reviewer,
    /// and a published hike's takedown has no queue row to go by.
    private(set) var isReviewer = false

    @ObservationIgnored private let transport: (any CommunityPublishing)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// Which request the state belongs to. A cancelled `Task` still runs to its
    /// end, and without this one that ``stopBrowsing()`` abandoned would clear
    /// ``isLoading`` under the request after it.
    @ObservationIgnored private var loadGeneration = 0
    /// The submissions dropped since the last read went out, whose answer can
    /// still hold them.
    @ObservationIgnored private var droppedSinceRead: Set<String> = []
    /// Whether this launch has asked, and not been left without an answer.
    @ObservationIgnored private var hasAsked = false
    /// When a selection of the tab may ask again after a read that answered
    /// nothing, or `nil` when none failed.
    @ObservationIgnored private var retryNotBefore: Date?
    @ObservationIgnored private let now: () -> Date
    /// Requests that reached the transport, for the suites to count.
    @ObservationIgnored private(set) var issuedRequests = 0

    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// How long after a read that answered nothing a selection of the tab may
    /// ask again: long enough that tapping between the segments with no signal
    /// does not ask on every tap.
    static let retryDelay: TimeInterval = 30

    init(transport: (any CommunityPublishing)?, now: @escaping () -> Date = { .now }) {
        self.transport = transport
        self.now = now
    }

    /// The *Community* tab was selected. Asks until the launch has an answer.
    func startBrowsing() {
        guard !hasAsked else { return }
        if let retryNotBefore, now() < retryNotBefore { return }
        refresh()
    }

    /// Asks again, whatever has been asked before.
    func refresh() {
        guard let transport else { return }
        guard !isLoading else { return }
        hasAsked = true
        isLoading = true
        issuedRequests += 1
        droppedSinceRead = []
        loadGeneration += 1
        let generation = loadGeneration
        // Nothing to cancel: a request in flight has returned above, and
        // ``stopBrowsing()`` clears `loadTask`.
        loadTask = Task { [weak self] in
            let answer: Result<CommunityReviewBatch, any Error>
            do {
                answer = .success(try await transport.reviewQueue())
            } catch {
                answer = .failure(error)
            }
            self?.settle(answer, generation: generation)
        }
    }

    /// Records what a read came back with, unless it was abandoned. Whatever
    /// cancels ``loadTask`` has to move the generation on, as
    /// ``stopBrowsing()`` does.
    private func settle(_ answer: Result<CommunityReviewBatch, any Error>, generation: Int) {
        guard generation == loadGeneration else { return }
        isLoading = false
        retryNotBefore = nil
        switch answer {
        case .success(let batch):
            // In the role, however few rows came back.
            isReviewer = true
            waiting = batch.excluding(submissions: droppedSinceRead)
        case .failure(CommunityFailure.notPermitted):
            // The ordinary answer, so not logged.
            isReviewer = false
        case .failure(CommunityFailure.notSignedIn):
            // The launch's answer too, but no word about the role, so
            // ``isReviewer`` stays.
            break
        case .failure(let failure):
            // Logged and never drawn. ``isReviewer`` stays, or a lost signal
            // would take a reviewer's takedown action away.
            Self.logger.error(
                "Could not read the review queue: \(failure.localizedDescription, privacy: .public)"
            )
            hasAsked = false
            retryNotBefore = now().addingTimeInterval(Self.retryDelay)
        }
    }

    /// The tab was left. Abandons a request still in flight and keeps the rows,
    /// because the launch asks once and nothing would bring them back.
    func stopBrowsing() {
        loadTask?.cancel()
        loadTask = nil
        // A request cancelled on the way out never answered, so the launch has
        // not asked yet, and what it brings back must not hold the next
        // selection behind ``retryDelay``.
        if isLoading {
            hasAsked = false
            loadGeneration += 1
        }
        isLoading = false
    }

    /// Whether a decision about this submission is on its way. For the views
    /// that draw it, and never for the list's body.
    func isDeciding(_ submissionID: String) -> Bool {
        deciding.contains(submissionID)
    }

    /// Says that a decision is on its way, or answers `false` where one is
    /// already. ``endDecision(about:)`` has to follow however it ends, or the
    /// row cannot be opened for the rest of the launch.
    func beginDecision(about submissionID: String) -> Bool {
        guard deciding.insert(submissionID).inserted else { return false }
        // A half-finished takedown's too, because this one may publish it again.
        dropOutcome(about: submissionID)
        return true
    }

    func endDecision(about submissionID: String) {
        deciding.remove(submissionID)
    }

    /// Takes one entry out, because it has been published or declined, here or
    /// by another reviewer. At once and not by asking again, or a reviewer
    /// would see a hike they have just dealt with.
    func forget(_ submission: CommunityPendingSubmission) {
        drop(submission.submissionID)
        spendTheLaunchsQuestion()
    }

    /// Takes one contributed set out. Not one method by id for both, because a
    /// row's own id is its notice's.
    func forget(_ photos: CommunityPendingPhotos) {
        drop(photos.photoSubmissionID)
        spendTheLaunchsQuestion()
    }

    private func drop(_ submissionID: String) {
        droppedSinceRead.insert(submissionID)
        waiting = waiting.excluding(submissions: [submissionID])
    }

    // MARK: - Answers

    /// Keeps `outcome` until the reviewer has read it, or finished it.
    func keep(_ outcome: CommunityReviewOutcome) {
        if let index = outcomes.firstIndex(where: { $0.submissionID == outcome.submissionID }) {
            outcomes[index] = outcome
        } else {
            outcomes.append(outcome)
        }
    }

    /// What the reviewer has not read about a submission, for the screen about
    /// it.
    func unreadOutcome(about submissionID: String) -> CommunityReviewOutcome? {
        outcomes.first { $0.submissionID == submissionID && !$0.isRead }
    }

    func markOutcomeRead(about submissionID: String) {
        guard var outcome = unreadOutcome(about: submissionID) else { return }
        if outcome.isUnfinished {
            outcome.isRead = true
            keep(outcome)
        } else {
            dropOutcome(about: submissionID)
        }
    }

    private func dropOutcome(about submissionID: String) {
        outcomes = outcomes.filter { $0.submissionID != submissionID }
    }

    // MARK: - Takedowns

    /// Takes a published hike down. Answers `nil` when nothing was removed: it
    /// failed, which ``outcomes`` says, or a decision about its submission is
    /// on its way and nothing was sent.
    func takeDown(_ listing: CommunityListing) async -> CommunityTakedownOutcome? {
        // A curated route has none, and nothing past here refuses its id as the
        // name of a record to delete.
        guard let submissionID = listing.submissionID else { return nil }
        return await takeDown(.route, published: listing.id, submissionID: submissionID, named: listing.title)
    }

    /// Takes a published contribution's photographs down, on the same terms,
    /// and records them as gone.
    ///
    /// Recorded on both outcomes, because the photographs are off the hike once
    /// the first delete lands.
    func takeDown(_ contribution: CommunityPhotoAttribution) async -> CommunityTakedownOutcome? {
        let outcome = await takeDown(
            .photos,
            published: contribution.contributionID,
            submissionID: contribution.photoSubmissionID,
            named: contribution.credit ?? ""
        )
        if outcome != nil { takenDownContributions.insert(contribution.contributionID) }
        return outcome
    }

    /// Deletes what an unfinished takedown left behind.
    func finishTakedown(_ outcome: CommunityReviewOutcome) async {
        guard outcome.isUnfinished else { return }
        _ = await takeDown(
            outcome.kind,
            published: nil,
            submissionID: outcome.submissionID,
            named: outcome.name
        )
    }

    /// - Parameter publishedID: The published record, or `nil` once it is
    ///   deleted.
    private func takeDown(
        _ kind: CommunityUploadKind,
        published publishedID: String?,
        submissionID: String,
        named name: String
    ) async -> CommunityTakedownOutcome? {
        // Not ``beginDecision(about:)``, which drops the outcome: one that is
        // being finished stays in the list until it is.
        guard let transport, deciding.insert(submissionID).inserted else { return nil }
        defer { endDecision(about: submissionID) }
        var isUnlisted = publishedID == nil
            || outcomes.contains { $0.submissionID == submissionID && $0.isUnfinished }
        let failure: CommunityFailure
        do {
            let outcome: CommunityTakedownOutcome
            if let publishedID, !isUnlisted {
                outcome = try await transport.takeDown(kind, published: publishedID, submissionID: submissionID)
            } else {
                // Only the submission is left, and a decline deletes it with
                // any listing it has been published as since. A second takedown
                // would delete it from behind that one, whose name can differ.
                try await transport.decline(kind, submissionID: submissionID)
                outcome = .complete
            }
            switch outcome {
            case .complete:
                dropOutcome(about: submissionID)
                // A publish whose answer was lost has left its row here.
                let before = waiting
                drop(submissionID)
                if waiting != before { spendTheLaunchsQuestion() }
                HapticMoment.outcomeSucceeded.play()
                return .complete
            case .unlisted(let cleanupFailure):
                failure = cleanupFailure
                isUnlisted = true
            }
        } catch {
            failure = CommunityFailure(error)
        }
        keep(CommunityReviewOutcome(
            kind: kind,
            submissionID: submissionID,
            name: name,
            ending: isUnlisted ? .unfinished : .notTakenDown,
            failure: failure
        ))
        HapticMoment.outcomeFailed.play()
        return isUnlisted ? .unlisted(cleanupFailure: failure) : nil
    }

    /// Acting changes the answer, so the next selection of the tab asks again.
    /// Not at once: the list here is already right.
    private func spendTheLaunchsQuestion() {
        hasAsked = false
    }
}
