//
//  CloudSyncAccountRetryTests.swift
//  OpenHikesTests
//
//  An account read that cannot tell is not an answer, and nothing posts
//  `CKAccountChanged` after one, so the coordinator has to ask again by itself,
//  and to say so once it stops.
//
//  The coordinator is handed a scripted read and a clock this suite moves by
//  hand, so the waits between questions are barriers rather than sleeps, and
//  no question reaches CloudKit (*Deliberate test seams* in `AGENTS.md`).
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

@MainActor
@Suite("Cloud sync account retry")
struct CloudSyncAccountRetryTests {
    /// Answers in the order given, then keeps giving the last answer, and
    /// counts the questions.
    nonisolated final class ScriptedAccount: Sendable {
        private let state: Mutex<(answers: [CloudAccountStatus], asked: Int)>

        init(_ answers: [CloudAccountStatus]) {
            state = Mutex((answers, 0))
        }

        var asked: Int { state.withLock { $0.asked } }

        func read() -> CloudAccountStatus {
            state.withLock { state in
                state.asked += 1
                return state.answers.count > 1 ? state.answers.removeFirst() : state.answers[0]
            }
        }
    }

    private let clock = CommunitySearchClock()

    private func coordinator(answering account: ScriptedAccount) -> CloudSyncCoordinator {
        let defaults = Scratch.defaults()
        return CloudSyncCoordinator(
            defaults: defaults,
            isSyncingThisLaunch: true,
            accountStatus: { account.read() },
            clock: clock
        )
    }

    /// Lands the check under way, then waits for the retry it owes to start
    /// waiting on the clock.
    private func settleIntoRetry(_ coordinator: CloudSyncCoordinator) async {
        await coordinator.accountCheckLanded()
        #expect(coordinator.isWaitingToAskAboutTheAccount)
        await settleDelegateHop(until: "the retry waits on the clock") { clock.pendingWaits == 1 }
    }

    /// Moves the clock past `delay`, and lands the question the retry asks.
    private func elapse(
        _ delay: Duration,
        asking account: ScriptedAccount,
        of coordinator: CloudSyncCoordinator
    ) async {
        let asked = account.asked
        clock.advance(by: delay)
        await settleDelegateHop(until: "the retry asks again") { account.asked == asked + 1 }
        await coordinator.accountCheckLanded()
    }

    /// Asks every question there is, and has each answered `.unknown`.
    private func runOutOfQuestions(asking account: ScriptedAccount, of coordinator: CloudSyncCoordinator) async {
        coordinator.start()
        for delay in CloudSyncCoordinator.accountRetryDelays {
            await settleIntoRetry(coordinator)
            #expect(coordinator.status.title == "Checking iCloud…", "a question is still owed")
            await elapse(delay, asking: account, of: coordinator)
        }
    }

    @Test("an account that comes back unknown is asked about again, and the row leaves Checking iCloud…")
    func unknownThenAvailableSettlesTheRow() async {
        let account = ScriptedAccount([.unknown, .available])
        let coordinator = coordinator(answering: account)

        coordinator.start()
        await settleIntoRetry(coordinator)
        #expect(coordinator.status.title == "Checking iCloud…")

        // Mirroring finishing an import is not what the row answers from while
        // the account is unknown.
        let pass = CloudSyncPass(id: UUID(), startDate: .now)
        coordinator.apply(CloudSyncEvent(pass: pass, outcome: .began))
        coordinator.apply(CloudSyncEvent(pass: pass, outcome: .succeeded))
        #expect(coordinator.status.title == "Checking iCloud…")

        await elapse(CloudSyncCoordinator.accountRetryDelays[0], asking: account, of: coordinator)

        #expect(account.asked == 2)
        #expect(coordinator.status.account == .available)
        #expect(coordinator.status.title == "Synced with iCloud")
        #expect(!coordinator.isWaitingToAskAboutTheAccount, "a definite answer owes no further question")
    }

    @Test("an account that never answers is asked about a bounded number of times, and then is not ready")
    func retriesAreBounded() async {
        let account = ScriptedAccount([.unknown])
        let coordinator = coordinator(answering: account)

        await runOutOfQuestions(asking: account, of: coordinator)

        #expect(account.asked == CloudSyncCoordinator.accountRetryDelays.count + 1)
        #expect(!coordinator.isWaitingToAskAboutTheAccount)
        #expect(coordinator.status.title == "iCloud Isn’t Ready")
        #expect(coordinator.status.detail.contains("Settings app"), "it says what the hiker can do")
    }

    /// Or the row would go from the warning to "Checking iCloud…" and back
    /// each time the app comes to the front.
    @Test("a foregrounding leaves the row at not ready until an answer can tell")
    func notReadyStandsUntilAnAnswer() async {
        let account = ScriptedAccount([.unknown, .unknown, .unknown, .unknown, .unknown, .available])
        let coordinator = coordinator(answering: account)
        await runOutOfQuestions(asking: account, of: coordinator)

        coordinator.sceneDidBecomeActive()
        #expect(coordinator.status.title == "iCloud Isn’t Ready", "asked, and not answered")
        await settleIntoRetry(coordinator)
        #expect(coordinator.status.title == "iCloud Isn’t Ready", "answered, and still nobody can tell")

        await elapse(CloudSyncCoordinator.accountRetryDelays[0], asking: account, of: coordinator)

        #expect(coordinator.status.title == "Synced with iCloud")
    }

    /// An export that went through is proof that the warning no longer holds.
    @Test("a sync that goes through while iCloud is not ready asks about the account at once")
    func syncWhileNotReadyAsksAgain() async {
        let account = ScriptedAccount([.unknown, .unknown, .unknown, .unknown, .available])
        let coordinator = coordinator(answering: account)
        await runOutOfQuestions(asking: account, of: coordinator)

        let pass = CloudSyncPass(id: UUID(), startDate: .now)
        coordinator.apply(CloudSyncEvent(pass: pass, outcome: .began))
        coordinator.apply(CloudSyncEvent(pass: pass, outcome: .succeeded))
        #expect(coordinator.status.title == "iCloud Isn’t Ready", "only the account's own answer moves the row")
        await coordinator.accountCheckLanded()

        #expect(coordinator.status.title == "Synced with iCloud")
        #expect(coordinator.status.detail.contains("Last synced"))
    }

    @Test("turning the switch off ends the questions")
    func switchingOffCancelsTheRetry() async {
        let account = ScriptedAccount([.unknown])
        let coordinator = coordinator(answering: account)
        coordinator.start()
        await settleIntoRetry(coordinator)

        coordinator.isEnabled = false
        await coordinator.accountCheckLanded()

        #expect(!coordinator.isWaitingToAskAboutTheAccount)
        await settleDelegateHop(until: "the cancelled wait leaves the clock") { clock.pendingWaits == 0 }
        #expect(coordinator.status.title == "Restart to Apply")
    }

    @Test("a foregrounding asks at once and starts the questions over")
    func refreshReplacesTheWaitingRetry() async {
        let account = ScriptedAccount([.unknown, .unknown, .noAccount])
        let coordinator = coordinator(answering: account)
        coordinator.start()
        await settleIntoRetry(coordinator)

        coordinator.sceneDidBecomeActive()
        await settleIntoRetry(coordinator)
        #expect(account.asked == 2, "the foregrounding asked, the cancelled wait did not")

        await elapse(CloudSyncCoordinator.accountRetryDelays[0], asking: account, of: coordinator)

        #expect(coordinator.status.title == "No Apple Account")
        #expect(!coordinator.isWaitingToAskAboutTheAccount)
    }

    @Test("a foregrounding that still cannot tell keeps an export under way")
    func unknownRefreshKeepsAPassInFlight() async {
        let account = ScriptedAccount([.unknown, .unknown, .available])
        let coordinator = coordinator(answering: account)
        coordinator.start()
        await settleIntoRetry(coordinator)

        let pass = CloudSyncPass(id: UUID(), startDate: .now)
        coordinator.apply(CloudSyncEvent(pass: pass, outcome: .began))
        coordinator.sceneDidBecomeActive()
        await settleIntoRetry(coordinator)
        await elapse(CloudSyncCoordinator.accountRetryDelays[0], asking: account, of: coordinator)

        #expect(coordinator.status.title == "Syncing…", "the export has not ended, so the row must not say it synced")
        coordinator.apply(CloudSyncEvent(pass: pass, outcome: .succeeded))
        #expect(coordinator.status.title == "Synced with iCloud")
    }

    @Test("a foregrounding that still cannot tell keeps a problem mirroring raised")
    func unknownRefreshKeepsAFailure() async {
        let account = ScriptedAccount([.unknown, .unknown, .available])
        let coordinator = coordinator(answering: account)
        coordinator.start()
        await settleIntoRetry(coordinator)

        let pass = CloudSyncPass(id: UUID(), startDate: .now)
        coordinator.apply(CloudSyncEvent(pass: pass, outcome: .began))
        coordinator.apply(CloudSyncEvent(pass: pass, outcome: .failed("iCloud storage is full.")))
        coordinator.sceneDidBecomeActive()
        await settleIntoRetry(coordinator)
        await elapse(CloudSyncCoordinator.accountRetryDelays[0], asking: account, of: coordinator)

        #expect(coordinator.status.title == "Sync Problem")
        #expect(coordinator.status.detail == "iCloud storage is full.")
    }
}
