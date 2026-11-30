//
//  CommunityReviewQueue.swift
//  OpenHikes
//
//  What a reviewer has left to look at, and — for everybody else — an empty
//  list they never see.
//
//  ## Why this is not a permission check
//
//  Nothing in this app asks whether the hiker *may* review; it asks the server
//  for the queue and reads the answer. The queue is
//  ``CommunitySchema/noticeType``, which grants read to the `reviewer` role
//  and to nobody else, so asking for it *is* the check: the server comes back
//  with rows or refuses, and the refusal is what ``isReviewer`` records.
//
//  ``isReviewer`` is a cached answer rather than a claim, and forging it buys
//  nothing — every action it gates is refused by the server for an account
//  outside the role, so a modified build that sets it gets the buttons and a
//  permission failure behind each of them. It exists because *a reviewer with
//  an empty queue* and *not a reviewer* are different facts, and the second is
//  the only thing that can decide whether to offer a takedown on a hike that
//  is already published — which has no queue row to hang off.
//
//  That also decides where this type sits. It hangs off the *Community* tab
//  being selected, exactly as ``CommunityBrowser`` does, because the tab is
//  the opt-in and the repository's rule is that nothing reaches the network
//  until it is taken. One answer per launch rather than one request per
//  selection: almost every launch is a hiker who is not a reviewer, and asking
//  again on every tap between the two segments would spend a request on the
//  same empty answer forever. A reviewer who has just acted gets a fresh one
//  on their next selection of the tab — see ``forget(_:)`` — because acting is
//  the thing that changes the answer, and it is the only thing that does.
//
//  An *answer* is rows, the server's refusal, or a device with no account the
//  server could place in the role, which asking again would only repeat: a
//  signed-out hiker's launch spends its one request like everybody else's.
//  A read that failed otherwise, for want of a connection or a service that
//  was busy, answered nothing, so a later selection of the tab asks again, no
//  sooner than ``retryDelay`` after it: a reviewer who opened the tab in a
//  valley otherwise had no queue for the rest of the launch. A read abandoned
//  by leaving the tab answers nothing either way, and holds nothing back.
//
//  That budget is why the rows outlive the tab — see ``stopBrowsing()``. A
//  list held for one request a launch and thrown away on every tap between
//  the segments is a list that is gone for the rest of the launch, which is
//  exactly what it was.
//
//  ## Why a failed load says nothing
//
//  This is the one list in the feature that fails silently, and it is
//  deliberate rather than an oversight of the kind the browse path was fixed
//  for. Every hiker's app runs this query. A phone in a valley would put a
//  *couldn't load the review queue* row in front of somebody who has no queue
//  and no idea what one is — so a failure here draws nothing, exactly as an
//  empty answer draws nothing, and goes to the log instead.
//
//  The *actions* are the opposite and must stay that way. Publishing and
//  declining are done by somebody who is demonstrably in the role, looking at
//  a hike they chose, and a failure there is reported on the screen that asked
//  — see ``CommunityReviewView``. Silence is right for a question nobody
//  asked and wrong for an answer somebody is waiting on.
//

import Foundation
import os

/// The submissions waiting for a person, held for as long as the tab is up.
///
/// A `@MainActor` `@Observable` reference for the reason ``CommunityBrowser``
/// is one: it is read from a SwiftUI body and written from a `Task` that
/// finished a network request.
@MainActor
@Observable
final class CommunityReviewQueue {
    /// Hikes waiting for a person, oldest first. Empty for everybody who is
    /// not a reviewer, which is the whole access control — see this file's
    /// header.
    private(set) var pending: [CommunityPendingSubmission] = []

    /// Photographs waiting for a person, oldest first.
    ///
    /// The second half of one answer rather than a second question — both
    /// arrive from the single ``CommunityTransporting/reviewQueue()`` call
    /// this launch spends, because the queue is asked for by everybody and
    /// almost none of them is a reviewer. See ``CommunityReviewBatch``.
    private(set) var pendingPhotos: [CommunityPendingPhotos] = []

    /// Contributions this reviewer has taken down since the app launched.
    ///
    /// Held here rather than on the screen that did it, because the screen
    /// that has to *stop drawing them* is two pushes away: the takedown is
    /// performed from the gallery and the photographs are on the trail behind
    /// it, whose detail was downloaded once on open and is not fetched again
    /// when the hiker comes back to it. See
    /// ``CommunityHikeView/visible(_:)``.
    ///
    /// A launch is the right lifetime. The records are gone for everybody, so
    /// the next open of that trail will not return them and nothing has to be
    /// remembered across one — what this covers is the single screen still
    /// holding an answer from before the delete.
    ///
    /// Empty for everybody who is not a reviewer, like ``pending`` beside it
    /// and by the same route: the only thing that adds to it is a takedown the
    /// server accepted.
    private(set) var takenDownContributions: Set<String> = []

    /// Whether there is anything at all to review.
    ///
    /// What the section is drawn on. Asked of both halves together because
    /// the section is one section: a reviewer with two contributions and no
    /// hikes has work waiting, and a rule that read only ``pending`` would
    /// have hidden it.
    var hasWork: Bool { !pending.isEmpty || !pendingPhotos.isEmpty }

    /// How many things are waiting, which is what the header counts.
    var workCount: Int { pending.count + pendingPhotos.count }

    /// Whether a request is in flight.
    ///
    /// Read only to keep a second one from starting. Nothing draws a spinner
    /// for this: a list that is invisible until it has rows has nothing to
    /// show a spinner *in*, and putting one in the Community tab for every
    /// hiker would advertise a feature almost none of them have.
    private(set) var isLoading = false

    /// Whether the server let this account read the queue at all.
    ///
    /// The one thing on the device that says *reviewer*, and it is not a
    /// stored claim: it is the last answer the server gave, false until one
    /// arrives. A reviewer whose queue is empty is still a reviewer, which is
    /// exactly the case an empty ``pending`` cannot express and the reason
    /// this is separate from it — a hike that is already published has no
    /// queue row, so offering a takedown on one has nothing else to go on.
    ///
    /// Forging it buys nothing: every action it gates is refused by the
    /// server for an account outside the role, so a modified build that sets
    /// it gets the buttons and a permission failure behind each of them.
    private(set) var isReviewer = false

    @ObservationIgnored private let transport: (any CommunityTransporting)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// Which request the state belongs to.
    ///
    /// A cancelled `Task` still runs to its end, so a request that
    /// ``stopBrowsing()`` abandoned comes back after a later ``refresh()`` may
    /// already have set ``isLoading`` again. Without this it would clear the
    /// flag out from under the request in flight, and the guard that keeps two
    /// requests from overlapping would stop holding — for the reader who
    /// wonders why the cancel there is not enough on its own. Leaving the tab
    /// moves it on: see ``stopBrowsing()``.
    @ObservationIgnored private var loadGeneration = 0
    /// Whether this launch has asked, and not been left without an answer.
    /// See the header for why the answer is not asked for again on every tab
    /// selection.
    @ObservationIgnored private var hasAsked = false
    /// When a selection of the tab may ask again after a read that answered
    /// nothing, or `nil` when none failed.
    @ObservationIgnored private var retryNotBefore: Date?
    @ObservationIgnored private let now: () -> Date
    /// Requests that reached the transport, which is what proves the paragraph
    /// above rather than merely asserting it.
    @ObservationIgnored private(set) var issuedRequests = 0

    private static let logger = Logger(subsystem: "OpenHikes", category: "Community")

    /// How long after a read that answered nothing a selection of the tab may
    /// ask again. Long enough that tapping between the segments in a valley
    /// does not ask on every tap, short enough that a reviewer back in signal
    /// has the queue on their next look.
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
    ///
    /// What ``startBrowsing()`` runs until the launch has an answer, and what
    /// it runs again after a decision has spent that answer — see
    /// ``forget(_:)``.
    func refresh() {
        guard let transport else { return }
        guard !isLoading else { return }
        hasAsked = true
        isLoading = true
        issuedRequests += 1
        loadGeneration += 1
        let generation = loadGeneration
        // Nothing to cancel: the guard above has returned while a request
        // runs, and ``stopBrowsing()`` clears `loadTask` whenever it ends one
        // early. The task inherits this type's main actor, so it settles each
        // outcome by a direct call.
        loadTask = Task { [weak self] in
            let result: CommunityReviewBatch
            do {
                result = try await transport.reviewQueue()
            } catch CommunityFailure.notPermitted {
                // The ordinary answer for almost every launch, and not an
                // error in any sense a hiker would recognise: they asked for
                // nothing and are owed nothing. Recorded rather than reported.
                self?.answeredRefused(generation: generation)
                return
            } catch CommunityFailure.notSignedIn {
                // No account the server could place in the role, which the
                // next selection would only be told again: settled as a
                // refusal is, so a signed-out hiker's launch spends one
                // request. ``isReviewer`` is left alone, since this is no
                // word from the server about the role.
                self?.answeredSignedOut(generation: generation)
                return
            } catch {
                // A real failure — no network, a busy service — and still
                // deliberately quiet. See *Why a failed load says nothing*.
                // ``isReviewer`` is left alone rather than set false: a
                // reviewer in a valley is still a reviewer, and dropping the
                // answer would take the takedown action away for the rest of
                // the launch.
                Self.logger.error(
                    """
                    Could not read the review queue: \
                    \(error.localizedDescription, privacy: .public)
                    """
                )
                self?.answeredNothing(generation: generation)
                return
            }
            guard !Task.isCancelled else {
                self?.answeredCancelled(generation: generation)
                return
            }
            self?.answered(result, generation: generation)
        }
    }

    /// A read that succeeded: the account is in the role, however few rows
    /// came back with it.
    private func answered(_ result: CommunityReviewBatch, generation: Int) {
        guard generation == loadGeneration else { return }
        isReviewer = true
        pending = result.hikes
        pendingPhotos = result.photographs
        retryNotBefore = nil
        isLoading = false
    }

    /// A read the server refused: the account is not in the role, which is
    /// the launch's answer.
    private func answeredRefused(generation: Int) {
        guard generation == loadGeneration else { return }
        isReviewer = false
        retryNotBefore = nil
        isLoading = false
    }

    /// A read whose task was cancelled: whatever it brought back does not
    /// count.
    private func answeredCancelled(generation: Int) {
        guard generation == loadGeneration else { return }
        isLoading = false
    }

    /// A read that failed for want of a connection or a busy service: the
    /// launch has not had its answer, so a later selection of the tab asks
    /// again, no sooner than ``retryDelay`` from now.
    private func answeredNothing(generation: Int) {
        guard generation == loadGeneration else { return }
        hasAsked = false
        retryNotBefore = now().addingTimeInterval(Self.retryDelay)
        isLoading = false
    }

    /// A read refused for want of an account: the launch's answer, as a
    /// refusal is, though not one about the role.
    private func answeredSignedOut(generation: Int) {
        guard generation == loadGeneration else { return }
        retryNotBefore = nil
        isLoading = false
    }

    /// The tab was left. Abandons a request still in flight; keeps the rows.
    ///
    /// The rows stay, and this is the one place this type deliberately parts
    /// company with ``CommunityBrowser/stopBrowsing()``, which drops its own.
    /// The browser's results are an answer about *an area of the map*, and the
    /// map moves while the list is away, so holding them would be holding
    /// something that may since have become untrue. A queue is not an answer
    /// about anywhere. Nothing a reviewer does between the two segments can
    /// make it wrong, and the once-a-launch rule means there is no second
    /// request coming to replace what is thrown away.
    ///
    /// Emptying it here is what made the section vanish on the way back and
    /// stay vanished until the app was relaunched: the rows went, and
    /// ``startBrowsing()`` then declined to ask for them again because the
    /// launch had already had its question. The two rules were each defensible
    /// and could not both hold.
    ///
    /// ``isReviewer`` stays for the same reason: it is a fact about the
    /// account rather than about the list.
    func stopBrowsing() {
        loadTask?.cancel()
        loadTask = nil
        // A request cancelled on the way out never answered, so the launch has
        // not in fact asked yet — otherwise leaving the tab during the one
        // request of the launch would lose it, which is the same disappearance
        // in a narrower window. Nor may anything it brings back count: a
        // cancelled read usually comes back as a failure, and taken for one
        // it would hold the next selection behind ``retryDelay`` for a read
        // nobody waited for.
        if isLoading {
            hasAsked = false
            loadGeneration += 1
        }
        isLoading = false
    }

    /// Takes one entry out, because it has been published or declined.
    ///
    /// Locally and at once, rather than by asking the server again. The
    /// decision has already landed — both actions delete the notice — and a
    /// round trip before the row disappears would leave a reviewer looking at
    /// a hike they have just dealt with, which is the state that invites doing
    /// it twice.
    func forget(_ submission: CommunityPendingSubmission) {
        pending.removeAll { $0.id == submission.id }
        spendTheLaunchsQuestion()
    }

    /// Takes one contributed set out, for the same reason and in the same
    /// breath.
    ///
    /// A second method rather than one taking an id, because the two lists are
    /// keyed on notices of the same type and a single `removeAll` across both
    /// would silently take the wrong row out on the day two notices collide.
    /// See ``CommunityReviewBatch`` for why the two stay apart.
    func forget(_ photos: CommunityPendingPhotos) {
        pendingPhotos.removeAll { $0.id == photos.id }
        spendTheLaunchsQuestion()
    }

    /// Records a contribution this reviewer has just removed.
    ///
    /// Not a `forget(_:)`: a contribution taken down from the gallery was
    /// never in ``pendingPhotos`` — it had been published, which is how
    /// somebody was looking at it — so there is no queue row to drop and no
    /// reason to spend the launch's question. What it changes is what the
    /// trail behind the gallery may still draw.
    func tookDown(contribution id: String) {
        takenDownContributions.insert(id)
    }

    /// Takes a published contribution's photographs down through `transport`,
    /// and records them as gone the moment they are.
    ///
    /// Recorded on *both* outcomes and never on a throw, which is the reason
    /// this is a method here and not two lines in the view. The photographs
    /// are off the hike for everybody once the first delete lands, so
    /// ``CommunityPhotoTakedownOutcome/unlisted(cleanupFailure:)`` has to hide
    /// them from the trail behind the gallery exactly as
    /// ``CommunityPhotoTakedownOutcome/complete`` does — a trail whose detail
    /// was downloaded before the delete would otherwise go on drawing
    /// photographs the next open will not return. A throw is the opposite
    /// claim, that nothing was removed, and recording it would hide pictures
    /// that are still published.
    ///
    /// Safe to call again after a partial outcome: the transport tolerates the
    /// published record already being gone, and recording an id twice changes
    /// nothing.
    func takeDown(
        _ contribution: CommunityPhotoContribution,
        through transport: any CommunityTransporting
    ) async throws -> CommunityPhotoTakedownOutcome {
        let outcome = try await transport.takeDownPhotos(contribution)
        tookDown(contribution: contribution.id)
        return outcome
    }

    /// The launch's one question is spent: acting is the thing that changes
    /// the answer, so the next time the tab is taken this asks again rather
    /// than redrawing a list from before the decision.
    ///
    /// Not a request *now* — the reviewer is on their way back to a list this
    /// device has already corrected, and a round trip in front of it would buy
    /// them nothing they cannot see.
    private func spendTheLaunchsQuestion() {
        hasAsked = false
    }
}
