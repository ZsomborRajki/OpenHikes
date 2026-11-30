//
//  CloudSyncAccountRetryTests.swift
//  OpenHikesTests
//
//  An account read that cannot tell is not an answer, and nothing posts
//  `CKAccountChanged` after one: before #1785 a launch whose first read threw
//  or came back `.couldNotDetermine` said "Checking iCloud…" until the hiker
//  left the app and came back, whatever mirroring went on to do.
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

    private func coordinator(answering account: ScriptedAccount) throws -> CloudSyncCoordinator {
        let defaults = try #require(UserDefaults(suiteName: "CloudSyncAccountRetryTests-\(UUID().uuidString)"))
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

    @Test("an account that comes back unknown is asked about again, and the row leaves Checking iCloud…")
    func unknownThenAvailableSettlesTheRow() async throws {
        let account = ScriptedAccount([.unknown, .available])
        let coordinator = try coordinator(answering: account)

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

    @Test("an account that never answers is asked about a bounded number of times")
    func retriesAreBounded() async throws {
        let account = ScriptedAccount([.unknown])
        let coordinator = try coordinator(answering: account)

        coordinator.start()
        for delay in CloudSyncCoordinator.accountRetryDelays {
            await settleIntoRetry(coordinator)
            await elapse(delay, asking: account, of: coordinator)
        }

        #expect(account.asked == CloudSyncCoordinator.accountRetryDelays.count + 1)
        #expect(!coordinator.isWaitingToAskAboutTheAccount)
        #expect(coordinator.status.title == "Checking iCloud…")
    }

    @Test("turning the switch off ends the questions")
    func switchingOffCancelsTheRetry() async throws {
        let account = ScriptedAccount([.unknown])
        let coordinator = try coordinator(answering: account)
        coordinator.start()
        await settleIntoRetry(coordinator)

        coordinator.isEnabled = false
        await coordinator.accountCheckLanded()

        #expect(!coordinator.isWaitingToAskAboutTheAccount)
        await settleDelegateHop(until: "the cancelled wait leaves the clock") { clock.pendingWaits == 0 }
        #expect(coordinator.status.title == "Restart to Apply")
    }

    @Test("a foregrounding asks at once and starts the questions over")
    func refreshReplacesTheWaitingRetry() async throws {
        let account = ScriptedAccount([.unknown, .unknown, .noAccount])
        let coordinator = try coordinator(answering: account)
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
    func unknownRefreshKeepsAPassInFlight() async throws {
        let account = ScriptedAccount([.unknown, .unknown, .available])
        let coordinator = try coordinator(answering: account)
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
    func unknownRefreshKeepsAFailure() async throws {
        let account = ScriptedAccount([.unknown, .unknown, .available])
        let coordinator = try coordinator(answering: account)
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
