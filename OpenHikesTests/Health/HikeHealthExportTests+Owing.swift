//
//  HikeHealthExportTests+Owing.swift
//  OpenHikesTests
//
//  What the suites about a workout still owed to Health ask of the export
//  suite's harness.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeHealthExportTests.Harness {
    /// Waits for everything asked of Health for `hike` so far.
    func settle(_ hike: Hike) async {
        await recorder.workoutQueue.enqueue(for: hike.id) { /* a turn behind the export */ }.value
    }

    /// What a return to the foreground makes, waited for.
    func retry() async {
        guard let health = RouteEditWorkout.Health(
            recorder: recorder,
            container: context.container,
            defaults: defaults
        ) else {
            Issue.record("the harness's recorder has a writer")
            return
        }
        for task in RouteEditWorkout.retryOwed(through: health) {
            await task.value
        }
    }

    /// Whether `hike` owes Health a workout, as the store has it.
    func isOwed(_ hike: Hike) -> Bool {
        HikeLocalState.existing(for: hike.id, in: ModelContext(context.container))?
            .owedWorkoutFiling != nil
    }
}
