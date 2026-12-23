//
//  WatchWalkHealthExportTests+Retry.swift
//  OpenHikesTests
//
//  A walk whose first write Health would not take (#1990).
//
//  The walk arrived, became a hike and earned its receipt, and the write
//  failed for a reason that passes. Nothing tried again. A redelivery is the
//  same walk and writes nothing, rightly, so once the receipt had gone the
//  walk could never reach Health. Now its line is owed from the save that
//  keeps it, and the return to the foreground that retries an edit's
//  replacement writes it, out before in.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension WatchWalkHealthExportTests {
    @Test("a walk Health would not take is written once it will, and once only")
    func aFailedWriteIsRetried() async throws {
        let harness = try Harness(savesToHealth: .on)
        harness.writer.failure = .unavailable
        let walk = WatchWalkImportTests.Fixture.walk()

        let outcome = await harness.arrive(walk)
        let saved = try Self.saved(outcome)
        #expect(outcome.deservesReceipt, "the receipt is for the save, not for Health")
        #expect(harness.writer.written.count == 1)

        harness.writer.failure = nil
        #expect(await harness.arrive(walk) == .alreadyImported(saved.hikeID))
        #expect(harness.writer.written.count == 1, "a redelivery is the same walk, and writes nothing")

        await harness.retry()

        #expect(harness.writer.written.count == 2)
        let request = try #require(harness.writer.written.last)
        #expect(request.hikeID == saved.hikeID)
        #expect(request.route == saved.route)
        #expect(request.distanceMeters == saved.distanceMeters)
        #expect(harness.writer.deletedToReplace == [saved.hikeID], "out before in")
        #expect(harness.isOwed(saved.hikeID) == false)

        await harness.retry()
        #expect(harness.writer.written.count == 2, "nothing is owed once Health has it")
    }

    /// A process the system ends between the import's save and the export,
    /// which waits behind the receipt and the republish, still owes the walk.
    @Test("a walk's line is owed from the save that keeps it, before Health is asked anything")
    func theImportFilesTheLine() async throws {
        let harness = try Harness(savesToHealth: .on)
        let walk = WatchWalkImportTests.Fixture.walk()

        let outcome = await WatchWalkImport.store(walk, in: harness.container, owingHealth: true)
        let saved = try Self.saved(outcome)

        #expect(harness.isOwed(saved.hikeID))
        #expect(saved.owedWorkoutFiling != nil)
        await harness.retry()
        #expect(harness.writer.written.map(\.route) == [saved.route])
        #expect(harness.isOwed(saved.hikeID) == false)

        await harness.export.export(walk, after: outcome)
        #expect(harness.writer.written.count == 1, "the retry made it, so the export behind it writes nothing")
    }

    @Test("a walk that lands owes nothing")
    func aWriteThatLandsOwesNothing() async throws {
        let harness = try Harness(savesToHealth: .on)

        let saved = try Self.saved(await harness.arrive(WatchWalkImportTests.Fixture.walk()))

        #expect(harness.isOwed(saved.hikeID) == false)
        await harness.retry()
        #expect(harness.writer.written.count == 1)
    }

    @Test("a walk saved with the switch off owes nothing", arguments: [Harness.Switch.neverSet, .off])
    func nothingIsOwedWithTheSwitchOff(savesToHealth: Harness.Switch) async throws {
        let harness = try Harness(savesToHealth: savesToHealth)

        let saved = try Self.saved(await harness.arrive(WatchWalkImportTests.Fixture.walk()))

        #expect(saved.owedWorkoutFiling == nil)
        #expect(harness.isOwed(saved.hikeID) == false)
    }

    /// The hiker's answer is not a failure that passes. A question the
    /// system could not put is not an answer.
    @Test(
        "only a write that can still land is owed",
        arguments: [(HikeWorkoutFailure.unavailable, true), (.notDetermined, true), (.notAuthorized, false)]
    )
    func onlyAPassingFailureIsOwed(failure: HikeWorkoutFailure, isOwed: Bool) async throws {
        let harness = try Harness(savesToHealth: .on)
        harness.writer.failure = failure

        let saved = try Self.saved(await harness.arrive(WatchWalkImportTests.Fixture.walk()))
        harness.writer.failure = nil
        await harness.retry()

        #expect(harness.writer.written.count == (isOwed ? 2 : 1))
        #expect(harness.writer.deletedToReplace == (isOwed ? [saved.hikeID] : []))
        #expect(harness.isOwed(saved.hikeID) == false)
    }

    private static func saved(_ outcome: WatchWalkImportOutcome) throws -> ImportedWatchWalk {
        guard case .imported(let saved) = outcome else {
            throw UnexpectedOutcome(outcome: outcome)
        }
        return saved
    }

    private struct UnexpectedOutcome: Error {
        // periphery:ignore - never read: it is printed when the test throws.
        let outcome: WatchWalkImportOutcome
    }
}

extension WatchWalkHealthExportTests.Harness {
    /// What a return to the foreground makes, through this harness's writer
    /// and its queue, waited for.
    func retry() async {
        let health = RouteEditWorkout.Health(
            writer: writer,
            queue: export.queue,
            container: container,
            defaults: export.defaults,
            weatherState: export.weatherState
        )
        for task in RouteEditWorkout.retryOwed(through: health) {
            await task.value
        }
    }

    /// Whether the hike `hikeID` owes Health a workout, as the store has it.
    func isOwed(_ hikeID: UUID) -> Bool {
        HikeLocalState.existing(for: hikeID, in: ModelContext(container))?.owedWorkoutFiling != nil
    }
}
