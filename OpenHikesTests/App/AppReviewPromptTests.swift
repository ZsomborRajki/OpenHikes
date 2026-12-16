//
//  AppReviewPromptTests.swift
//  OpenHikesTests
//
//  When the App Store's rating prompt is asked for: after a walk that
//  finished its trail and never after one left partway, and never for a
//  moment with no scene in front. Asking after a named recording is
//  `HikeRecorderTests+StopQuestion.swift`'s. See ``AppReviewPrompt``.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("App review prompt")
struct AppReviewPromptTests {
    /// Stands in for StoreKit, counting the prompts put up.
    private final class Presenter {
        var count = 0
        var hasSceneInFront = true

        func present() -> Bool {
            guard hasSceneInFront else { return false }
            count += 1
            return true
        }
    }

    private let presenter = Presenter()

    private func prompt() -> AppReviewPrompt {
        AppReviewPrompt(present: presenter.present)
    }

    // MARK: Walks

    @Test(
        "a walk that reached its trail's end, or covered it before End, finished it",
        arguments: [
            (TrailWalkEndReason.reachedEnd, TrailWalkPolicy.reachedEndFraction),
            (.ended, TrailWalkPolicy.reachedEndFraction),
            (.ended, 1),
        ]
    )
    func finishedTrail(reason: TrailWalkEndReason, coveredFraction: Double) {
        #expect(AppReviewPolicy.finishedTrail(reason, coveredFraction: coveredFraction))
    }

    @Test(
        "a walk ended partway, abandoned, ended by an edit or recorded did not finish a trail",
        arguments: [
            (TrailWalkEndReason?.some(.ended), 0.5),
            (.abandoned, 1),
            (.routeChanged, 1),
            (.recorded, 1),
            (nil, 1),
        ]
    )
    func unfinishedTrail(reason: TrailWalkEndReason?, coveredFraction: Double) {
        #expect(!AppReviewPolicy.finishedTrail(reason, coveredFraction: coveredFraction))
    }

    @Test("a kept walk asks only when it finished its trail")
    func keptWalkAsksWhenFinished() throws {
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let prompt = prompt()

        prompt.walkWasKept(walk(in: context, covering: 500, of: 2000, reason: .ended))
        #expect(presenter.count == 0, "a quarter of a trail is not a finish")

        prompt.walkWasKept(walk(in: context, covering: 2000, of: 2000, reason: .reachedEnd))
        #expect(presenter.count == 1)
    }

    // MARK: Asking

    /// The system's limit is the only pacing: the app keeps no count, so
    /// every moment in front asks.
    @Test("every moment in front asks, and one with no scene in front asks nothing")
    func asksOnlyWithASceneInFront() {
        let prompt = prompt()
        prompt.ask(after: .recordingNamed)
        prompt.ask(after: .trailFinished)
        #expect(presenter.count == 2)

        presenter.hasSceneInFront = false
        prompt.ask(after: .trailFinished)
        #expect(presenter.count == 2)
    }

    private func walk(
        in context: ModelContext,
        covering covered: Double,
        of length: Double,
        reason: TrailWalkEndReason
    ) -> HikeWalk {
        let walk = HikeWalk(
            hikeID: UUID(),
            startedAt: .now,
            endedAt: .now.addingTimeInterval(3600),
            activeSeconds: 3000,
            coveredIntervals: [0, covered],
            furthestDistanceMeters: covered,
            routeDistanceMeters: length,
            endReason: reason
        )
        context.insert(walk)
        return walk
    }
}
