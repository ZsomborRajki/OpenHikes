//
//  SettleSupportTests.swift
//  OpenHikesTests
//
//  The wait the other suites stand on: that a condition may read an actor,
//  that one which never answers cannot hold a test, and that a wait which
//  fails says what it waited for, at the line that asked.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Settle support", .timeLimit(.minutes(1)))
struct SettleSupportTests {
    /// Long enough for a few looks at a condition, and all a failing wait here
    /// costs.
    private static let shortBudget = Duration.milliseconds(20)

    private actor Count {
        private(set) var value = 0

        func raise() { value += 1 }
    }

    @Test("a value an actor comes to later is waited for")
    func actorIsWaitedFor() async {
        let count = Count()
        let gate = TestGate()
        let raising = Task {
            await gate.wait()
            await count.raise()
        }
        var looks = 0

        await settleDelegateHop(until: "the count to be raised") {
            looks += 1
            // Raised only once the wait has seen it unraised.
            if looks == 2 { gate.open() }
            return await count.value == 1
        }

        await raising.value
        #expect(looks > 1)
    }

    /// What every caller from before a condition could `await` relies on: the
    /// state it named is still the state when the next line reads it.
    @available(iOS 26.0, *)
    @Test("a condition that does not suspend is answered with nothing run in between")
    func answeredInPlace() async {
        var hasTurned = false
        let turn = Task { hasTurned = true }

        await settle(until: "nothing", within: Self.shortBudget) { true }

        #expect(!hasTurned)
        await turn.value
    }

    @Test("a condition stuck on something that never answers fails by name instead of holding the test")
    func stuckConditionIsLeft() async {
        let gate = TestGate()
        let line = #line + 2
        await withKnownIssue {
            await settle(until: "the stuck actor", within: Self.shortBudget) {
                await gate.wait()
                return true
            }
        } matching: { issue in
            Self.issue(issue, says: "waiting for the stuck actor. The condition itself never answered.", at: line)
        }
        gate.open()
    }

    @Test("an effect that never comes fails by name, at the line that waited")
    func missingEffectIsNamed() async {
        let count = Count()
        let line = #line + 2
        await withKnownIssue {
            await settle(until: "the count to be raised", within: Self.shortBudget) { await count.value == 1 }
        } matching: { issue in
            Self.issue(issue, says: "Timed out after 0.02 seconds waiting for the count to be raised.", at: line)
        }
    }

    /// Through the function the suites call, which a cancelled test need not
    /// wait the whole budget for.
    @Test("a cancelled wait says so, at its caller's line")
    func cancelledWaitIsNamed() async {
        let line = #line + 4
        await withKnownIssue {
            await Task {
                withUnsafeCurrentTask { $0?.cancel() }
                await settleDelegateHop(until: "an effect") { false }
            }.value
        } matching: { issue in
            Self.issue(issue, says: "Cancelled while waiting for an effect.", at: line)
        }
    }

    nonisolated private static func issue(_ issue: Issue, says words: String, at line: Int) -> Bool {
        issue.sourceLocation?.line == line && issue.comments.contains { $0.rawValue.hasSuffix(words) }
    }
}
