//
//  HikeWorkoutExportRetryTests.swift
//  OpenHikesTests
//
//  A recording whose first write Health would not take (#1990).
//
//  The hike was saved and the write failed for a reason that passes, and
//  nothing tried again: the export logged the failure and the recorder had
//  already moved on. Now the line is owed from the moment the hike is
//  saved, before Health hears anything, and the return to the foreground
//  that retries an edit's replacement writes it, out before in, so a write
//  that failed part way or never finished converges on one workout.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Hike Health export retry")
struct HikeWorkoutExportRetryTests {
    private typealias Harness = HikeHealthExportTests.Harness

    private static let startedAt = Date(timeIntervalSince1970: 1_757_000_000)

    @Test("a recording Health would not take is written once it will, and once only")
    func aFailedWriteIsRetried() async throws {
        let harness = try Self.harness()
        harness.writer.failure = .unavailable

        let hike = try harness.persist()
        await harness.settle(hike)
        #expect(harness.writer.written.count == 1)
        #expect(!hike.isRecording, "the hike is kept whatever Health answered")

        harness.writer.failure = nil
        await harness.retry()

        #expect(harness.writer.written.count == 2)
        let request = try #require(harness.writer.written.last)
        #expect(request.hikeID == hike.id)
        #expect(request.route == hike.route)
        #expect(request.distanceMeters == hike.distanceMeters)
        #expect(harness.writer.deletedToReplace == [hike.id], "out before in")
        #expect(harness.isOwed(hike) == false)

        await harness.retry()
        #expect(harness.writer.written.count == 2, "nothing is owed once Health has it")
    }

    /// A process that ends between the save and the write's turn, or in the
    /// middle of the write, still owes the workout: the line is on disk
    /// before Health hears anything.
    @Test("a recording's line is owed from its save, before Health is asked anything")
    func theSaveFilesTheLine() async throws {
        let harness = try Self.harness()

        let hike = try harness.persist()

        #expect(harness.writer.written.isEmpty, "precondition: Health has not been asked yet")
        let owed = HikeLocalState.existing(for: hike.id, in: ModelContext(harness.context.container))
        #expect(owed?.owedWorkoutRoute == hike.route)
        #expect(owed?.owedWorkoutDistanceMeters == hike.distanceMeters)
        await harness.settle(hike)
        #expect(harness.writer.written.count == 1)
        #expect(harness.isOwed(hike) == false)
    }

    /// The hiker's answer is not a failure that passes. A question the
    /// system could not put is not an answer.
    @Test(
        "only a write that can still land is owed",
        arguments: [(HikeWorkoutFailure.unavailable, true), (.notDetermined, true), (.notAuthorized, false)]
    )
    func onlyAPassingFailureIsOwed(failure: HikeWorkoutFailure, isOwed: Bool) async throws {
        let harness = try Self.harness()
        harness.writer.failure = failure

        let hike = try harness.persist()
        await harness.settle(hike)

        #expect(harness.isOwed(hike) == isOwed)
        harness.writer.failure = nil
        await harness.retry()
        #expect(harness.writer.written.count == (isOwed ? 2 : 1))
    }

    @Test("with the switch off the retry waits, and the line stays owed for when it is on")
    func theSwitchHoldsTheRetry() async throws {
        let harness = try Self.harness()
        harness.writer.failure = .unavailable
        let hike = try harness.persist()
        await harness.settle(hike)
        harness.writer.failure = nil

        harness.defaults.set(false, forKey: SettingsSwitch.saveHikesToHealth.key)
        await harness.retry()
        #expect(harness.writer.written.count == 1)
        #expect(harness.isOwed(hike))

        harness.defaults.set(true, forKey: SettingsSwitch.saveHikesToHealth.key)
        await harness.retry()
        #expect(harness.writer.written.count == 2)
        #expect(harness.isOwed(hike) == false)
    }

    @Test("a recording saved with the switch off owes nothing")
    func nothingIsOwedWithTheSwitchOff() async throws {
        let harness = try Harness(savesToHealth: .off, startedAt: Self.startedAt, weather: .idle, pausedSeconds: 0)

        let hike = try harness.persist()
        await harness.settle(hike)

        #expect(harness.isOwed(hike) == false)
        harness.defaults.set(true, forKey: SettingsSwitch.saveHikesToHealth.key)
        await harness.retry()
        #expect(harness.writer.written.isEmpty, "turning it on is not a reason to write hikes saved before")
    }

    /// The return to the foreground can come while the first write is
    /// still waiting its turn. The retry asked for after it finds nothing
    /// owed once it has landed.
    @Test("a retry asked for behind the first write writes nothing more")
    func aRetryBehindTheFirstWriteWritesNothing() async throws {
        let harness = try Self.harness()

        _ = try harness.persist()
        await harness.retry()

        #expect(harness.writer.written.count == 1)
        #expect(harness.writer.deletedToReplace.isEmpty)
    }

    // MARK: - Harness

    private static func harness() throws -> Harness {
        try Harness(savesToHealth: .on, startedAt: startedAt, weather: .idle, pausedSeconds: 0)
    }
}
