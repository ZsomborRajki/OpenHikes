//
//  SettleSupport.swift
//  OpenHikesTests
//
//  One place to wait for the `Task { @MainActor in … }` hop that every
//  `nonisolated` delegate callback in this app makes.
//
//  Each suite that needed such a wait used to spin its own fixed number of
//  `Task.yield()`s — 8 here, 32 there. That premise is wrong in a way that
//  only shows up under load: a yield hands the executor to whichever job is
//  next, not to this test's hop, so "8 turns" buys an amount of progress that
//  depends entirely on how busy the machine is. On a developer's machine it
//  passed. On CI it did not — `Map coordinator` and `Location publishing`
//  both failed in run 31834514456 with a first-fix flag still false
//  and a `routeFix` that was still nil, in tests that had by then been running
//  for 34 and 42 seconds without touching disk or network.
//
//  So wait for the effect rather than for a number of scheduler turns. A
//  caller names what it is waiting for, and the budget is a real deadline —
//  which turns a timeout into "waited 5s for X" instead of a bare failed
//  expectation further down.
//
//  A deadline is only meaningful if the test owns the machine while it runs,
//  and that is why `OpenHikes.xctestplan` marks both unit bundles
//  `parallelizable: false`. The bundle is main-actor isolated project-wide
//  (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`), so Swift Testing's
//  in-process parallelism could never run two tests at once anyway — it could
//  only interleave a thousand of them at their suspension points, all
//  contending for one executor. Run 33049137656 is what that costs: seven
//  recording tests started within two seconds of each other, and the first
//  five-second budget took *seventeen* seconds of wall time to notice it had
//  expired, because a 5 ms poll was not resumed for seconds at a time. Do not
//  reach for a bigger number here if this file starts failing again; check
//  that the plan still serializes first.
//

import Foundation
import Testing

/// How long a settle waits for its condition before recording a failure.
///
/// Generous on purpose. It is only ever paid by a test that is going to fail
/// anyway — a satisfied condition returns on the first check — so the cost of
/// being wrong here is a slow failure, while the cost of being too tight is
/// the flake this file exists to remove.
private let settleBudget = Duration.seconds(5)

/// How long to wait between checks once the fast path hasn't settled.
private let settlePollInterval = Duration.milliseconds(5)

/// The least a look at a condition is given to answer in.
private let settleLastLook = Duration.milliseconds(100)

/// Round trips to make when no condition is given.
///
/// One drains everything already enqueued. More than one is for the chains:
/// `LocationFixStreamTests` waits on a delegate hop that wakes an Observation
/// continuation that wakes a consumer task, and each of those steps can only
/// be enqueued once the step before it has run.
private let settleRoundTrips = 8

/// One trip through the main actor's own queue. An unstructured task enqueued
/// here sits behind anything a delegate callback enqueued before it, so by the
/// time this one runs, those have run.
@MainActor
private func mainActorRoundTrip() async {
    await Task { @MainActor in
        // Being scheduled at all is the point; there is nothing to do.
    }.value
}

/// One poll interval of a deadline loop. `false` means the task was cancelled
/// and the caller should stop.
///
/// Shared so that a suite whose wait is not a settle, because it returns what
/// it saw or keeps a budget of its own, spells the sleep the same way this
/// file does. `try? await Task.sleep` is the version to avoid: once the task
/// is cancelled, sleeping throws immediately, so swallowing the error turns
/// the loop into a tight spin that holds the main actor until the deadline
/// passes.
@MainActor
func settlePollTick() async -> Bool {
    do {
        try await Task.sleep(for: settlePollInterval)
        return true
    } catch {
        return false
    }
}

/// One look at a settle's condition, in a task of its own, so that a condition
/// awaiting something that never answers can be left behind at the deadline.
/// Awaited in place, it would hold the test for good.
@MainActor
private final class SettleLook {
    enum Answer {
        case holds
        case missing
        /// The condition has not come back.
        case pending
    }

    private var answer = Answer.pending
    private var task: Task<Void, Never>?

    /// A condition that does not suspend has answered by the time this
    /// returns, with nothing else on the main actor run in between. Before iOS
    /// 26 it answers a turn later.
    init(at condition: @escaping @MainActor () async -> Bool) {
        if #available(iOS 26.0, *) {
            task = Task.immediate { self.answer = await condition() ? .holds : .missing }
        } else {
            task = Task { self.answer = await condition() ? .holds : .missing }
        }
    }

    /// The answer by `limit`, or by the time the wait was cancelled.
    func answer(by limit: ContinuousClock.Instant) async -> Answer {
        while answer == .pending, ContinuousClock.now < limit {
            guard await settlePollTick() else { break }
        }
        if answer == .pending { task?.cancel() }
        return answer
    }
}

/// Lets the `Task { @MainActor in … }` hop that every delegate callback in
/// this app makes actually run, and — when `condition` is given — keeps
/// waiting until the effect of that hop is visible.
///
/// Always pass `condition` when the test has an observable effect to name.
/// Without one this still orders itself after anything already enqueued on the
/// main actor, and unwinds a few steps of chained enqueues, but it is a fixed
/// amount of progress again and it has nothing to report when that wasn't
/// enough. A named condition is the only version of this that is insensitive
/// to how loaded the machine is.
///
/// - Parameters:
///   - description: Named in the failure if the condition never holds.
///   - condition: The effect being waited for, evaluated on the main actor.
///     It may `await`, to read an actor. One that never comes back fails the
///     settle at the deadline as one that never holds does, and is left
///     suspended.
@MainActor
func settleDelegateHop(
    until description: Comment? = nil,
    sourceLocation: SourceLocation = #_sourceLocation,
    condition: (@MainActor () async -> Bool)? = nil
) async {
    guard let condition else {
        for _ in 0..<settleRoundTrips { await mainActorRoundTrip() }
        return
    }

    await mainActorRoundTrip()
    await settle(until: description, within: settleBudget, sourceLocation: sourceLocation, condition: condition)
}

/// The wait behind ``settleDelegateHop(until:sourceLocation:condition:)``.
/// Apart from it only so that `SettleSupportTests` can see a wait fail without
/// sitting out the budget: a suite that waits calls that one.
@MainActor
func settle(
    until description: Comment?,
    within budget: Duration,
    sourceLocation: SourceLocation = #_sourceLocation,
    condition: @escaping @MainActor () async -> Bool
) async {
    let deadline = ContinuousClock.now + budget
    var answer = SettleLook.Answer.pending
    var isCancelled = false
    while true {
        // A look begun on a busy machine as the budget ends still gets a
        // moment to answer.
        let limit = max(deadline, ContinuousClock.now + settleLastLook)
        answer = await SettleLook(at: condition).answer(by: limit)
        if answer == .holds { return }
        // Cancelled — a `.timeLimit` fired, or the run is being torn down —
        // the condition has had its last look above.
        if isCancelled || ContinuousClock.now >= deadline { break }
        isCancelled = !(await settlePollTick())
    }

    let effect = description?.rawValue ?? "the main-actor delegate hop to settle"
    let ending = isCancelled ? "Cancelled while" : "Timed out after \(budget)"
    let unanswered = answer == .pending && !isCancelled ? " The condition itself never answered." : ""
    Issue.record(
        Comment(rawValue: "\(ending) waiting for \(effect).\(unanswered)"),
        sourceLocation: sourceLocation
    )
}
