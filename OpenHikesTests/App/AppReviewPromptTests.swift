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

    @Test("a walk that reached its trail's end on its own finished it")
    func reachedEndFinishedTrail() {
        let fraction = TrailWalkPolicy.reachedEndFraction
        #expect(AppReviewPolicy.finishedTrail(.reachedEnd, coveredFraction: fraction, ending: .other))
    }

    @Test(
        "End and Save Hike finished the trail once the walk covered it",
        arguments: [TrailWalkPolicy.reachedEndFraction, 1]
    )
    func endAndSaveFinishedTrail(coveredFraction: Double) {
        #expect(AppReviewPolicy.finishedTrail(.ended, coveredFraction: coveredFraction, ending: .endAndSave))
    }

    @Test("End and Save Hike partway along did not finish the trail")
    func endAndSavePartwayDidNot() {
        #expect(!AppReviewPolicy.finishedTrail(.ended, coveredFraction: 0.5, ending: .endAndSave))
    }

    /// *Record Instead* and *End Hike and Record* close a walk as ended too,
    /// for a recording that is starting.
    @Test(
        "a walk closed any other way did not finish its trail, a recording taking over included",
        arguments: [TrailWalkEndReason?.some(.ended), .abandoned, .routeChanged, .recorded, nil]
    )
    func otherEndingsDidNot(reason: TrailWalkEndReason?) {
        #expect(!AppReviewPolicy.finishedTrail(reason, coveredFraction: 1, ending: .other))
    }

    @Test("a kept walk asks only when it finished its trail, and how it was closed decides")
    func keptWalkAsksWhenFinished() throws {
        let container = try ModelContainer.openHikes(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let prompt = prompt()

        prompt.walkWasKept(walk(in: context, covering: 2000, of: 2000, reason: .ended))
        #expect(presenter.count == 0, "a whole trail handed to a recording is not a finish")
        prompt.walkWasEndedAndSaved(walk(in: context, covering: 500, of: 2000, reason: .ended))
        #expect(presenter.count == 0, "a quarter of a trail is not a finish")

        prompt.walkWasKept(walk(in: context, covering: 2000, of: 2000, reason: .reachedEnd))
        #expect(presenter.count == 1)
        prompt.walkWasEndedAndSaved(walk(in: context, covering: 2000, of: 2000, reason: .ended))
        #expect(presenter.count == 2)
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
