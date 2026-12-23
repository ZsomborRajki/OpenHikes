//
//  HikeHealthExportTests+Owing.swift
//  OpenHikesTests
//
//  What the export suite and the ones about a workout still owed to Health ask
//  of the export suite's harness.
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

    /// That nothing but `earlier` was written so far: one more hike is saved
    /// with the switch on, and is the next one written. A write of a hike
    /// saved before it would have come first.
    func expectNextHikeWritten(
        after earlier: [UUID] = [],
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        defaults.set(true, forKey: SettingsSwitch.saveHikesToHealth.key)
        let next = try persist().id
        await settleDelegateHop(until: "the next hike to be written", sourceLocation: sourceLocation) {
            writer.written.contains { $0.hikeID == next }
        }
        #expect(writer.written.map(\.hikeID) == earlier + [next], sourceLocation: sourceLocation)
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
