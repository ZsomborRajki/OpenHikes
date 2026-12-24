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
//    asks this, and most have no idea what a review queue is. A failed action
//    is reported on the screen that asked.
//

import Foundation
import os

/// The submissions waiting for a person.
@MainActor
@Observable
final class CommunityReviewQueue {
    /// Hikes waiting for a person, oldest first.
    private(set) var pending: [CommunityPendingSubmission] = []

    /// Photographs waiting for a person, oldest first, from the same request.
    private(set) var pendingPhotos: [CommunityPendingPhotos] = []

    /// Contributions this reviewer has taken down since the app launched.
    ///
    /// Kept here because the trail behind the gallery was downloaded before the
    /// delete and is not fetched again (``CommunityHikeView/visible(_:)``). The
    /// next open will not return them.
    private(set) var takenDownContributions: Set<String> = []

    /// The submissions a decision is on its way about, by record name, which
    /// no two submissions of either kind share.
    ///
    /// Here because the reviewer can leave the review while a publish uploads.
    /// A decline sent from a second review meanwhile could leave a listing
    /// whose submission is deleted.
    private var deciding: Set<String> = []

    /// Whether there is anything at all to review, of either kind.
    var hasWork: Bool { !pending.isEmpty || !pendingPhotos.isEmpty }

    /// How many things are waiting, which is what the header counts.
    var workCount: Int { pending.count + pendingPhotos.count }

    /// Whether a request is in flight, to keep a second one from starting.
    /// Nothing draws it.
    private(set) var isLoading = false

    /// Whether the server let this account read the queue. Apart from
    /// ``pending``, because a reviewer with an empty queue is still a reviewer,
    /// and a published hike's takedown has no queue row to go by.
    private(set) var isReviewer = false

    @ObservationIgnored private let transport: (any CommunityTransporting)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// Which request the state belongs to. A cancelled `Task` still runs to its
    /// end, and without this one that ``stopBrowsing()`` abandoned would clear
    /// ``isLoading`` under the request after it.
    @ObservationIgnored private var loadGeneration = 0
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

    init(transport: (any CommunityTransporting)?, now: @escaping () -> Date = { .now }) {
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
            pending = batch.hikes
            pendingPhotos = batch.photographs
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
        deciding.insert(submissionID).inserted
    }

    func endDecision(about submissionID: String) {
        deciding.remove(submissionID)
    }

    /// Takes one entry out, because it has been published or declined. At once
    /// and not by asking again, or a reviewer would see a hike they have just
    /// dealt with.
    func forget(_ submission: CommunityPendingSubmission) {
        pending.removeAll { $0.id == submission.id }
        spendTheLaunchsQuestion()
    }

    /// Takes one contributed set out. Not one method by id for both lists,
    /// which could take the wrong row.
    func forget(_ photos: CommunityPendingPhotos) {
        pendingPhotos.removeAll { $0.id == photos.id }
        spendTheLaunchsQuestion()
    }

    /// Records a contribution this reviewer has just removed. It was published,
    /// so it has no queue row, and the launch's answer still stands.
    func tookDown(contribution id: String) {
        takenDownContributions.insert(id)
    }

    /// Takes a published contribution's photographs down through `transport`,
    /// and records them as gone.
    ///
    /// Recorded on both outcomes, because the photographs are off the hike once
    /// the first delete lands, and never on a throw, which says that nothing
    /// was removed. A second try after an unlisting never throws: whichever
    /// delete it failed at, only the cleanup is left.
    func takeDown(
        _ contribution: CommunityPhotoAttribution,
        through transport: any CommunityTransporting
    ) async throws -> CommunityTakedownOutcome {
        do {
            let outcome = try await transport.takeDownPhotos(contribution)
            tookDown(contribution: contribution.contributionID)
            return outcome
        } catch let error where takenDownContributions.contains(contribution.contributionID) {
            return .unlisted(cleanupFailure: CommunityFailure(error))
        }
    }

    /// Acting changes the answer, so the next selection of the tab asks again.
    /// Not at once: the list here is already right.
    private func spendTheLaunchsQuestion() {
        hasAsked = false
    }
}
