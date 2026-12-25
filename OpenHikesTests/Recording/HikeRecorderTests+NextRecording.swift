//
//  HikeRecorderTests+NextRecording.swift
//  OpenHikesTests
//
//  A recording begins with nothing of the one before it: no trail it named,
//  no town it started in and no title its Stop offered. Both ends of a
//  session clear the same list, `HikeRecorder.clearSessionScopedState()`, so
//  a start that some day skipped the reset would still begin clean (#1757).
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeRecorderTests {
    @Test("a recording started after a Stop offers no trail name or title from the last")
    func theNextRecordingOffersNothingFromTheLast() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        walk(recorder, to: 47.63, on: "Ridge Path")
        walk(recorder, to: 47.631, on: "Ridge Path")
        walk(recorder, to: 47.632, on: "Ridge Path")
        let offered = try #require(await recorder.suggestedTitle())
        let first = try await recorder.stop(offeredTitle: offered)
        try #require(first.title == offered, "precondition: the first walk took the trail's name")

        await recorder.start()
        source.deliver(fix(latitude: 47.64))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.641))

        #expect(recorder.trailNames.metersByName.isEmpty)
        #expect(recorder.offeredTitle == nil)
        #expect(await recorder.suggestedTitle() == nil)
        let second = try await recorder.stop()
        #expect(second.title == HikeRecorder.defaultTitle(for: second.date))
    }

    /// A cancelled prefetch still runs to its end, and the next recording can
    /// be fetching the same region by then.
    @Test("a prefetch the last recording cancelled leaves the next one's alone when it comes back")
    func aCancelledPrefetchLeavesTheNextOneAlone() async throws {
        let provider = ScriptedTrailGraph()
        provider.fetchGate.close()
        defer { provider.fetchGate.open() }
        let recorder = makeRecorder(trailGraphProvider: provider)
        await recorder.start()
        let spot = fix(latitude: 47.63)
        let region = try #require(provider.region(containing: spot.coordinate))
        source.deliver(spot)
        let cancelled = try #require(recorder.trailGraphPrefetchTasks[region])
        await settleDelegateHop(until: "the first prefetch to be out") { provider.fetchGate.isHolding }
        try #require(provider.fetchGate.isHolding)
        await recorder.discard()

        await recorder.start()
        source.deliver(spot)
        let current = try #require(recorder.trailGraphPrefetchTasks[region])
        provider.fetchGate.releaseOne()
        await cancelled.value

        #expect(recorder.trailGraphPrefetchTasks[region] == current, "the next one can still be cancelled")
        #expect(recorder.trailGraphPrefetchStates[region] == .fetching)
        await recorder.discard()
    }

    /// What `initializeSessionState(id:startedAt:)` clears by itself, without
    /// the reset every start path runs before it today.
    @Test("starting a session clears what a session owns even where no reset came first")
    func startingASessionClearsItsStateItself() {
        let recorder = makeRecorder()
        recorder.trailNames.add(meters: 500, on: "Ridge Path")
        recorder.offeredTitle = "Ridge Path"
        recorder.startPlaceName = "Budapest"
        recorder.hasAskedForStartPlace = true

        recorder.initializeSessionState(id: UUID(), startedAt: clock.now)

        #expect(recorder.trailNames.metersByName.isEmpty)
        #expect(recorder.offeredTitle == nil)
        #expect(recorder.startPlaceName == nil)
        #expect(!recorder.hasAskedForStartPlace)
        #expect(recorder.phase == .waitingForFix)
    }
}
