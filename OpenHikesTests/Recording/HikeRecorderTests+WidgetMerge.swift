//
//  HikeRecorderTests+WidgetMerge.swift
//  OpenHikesTests
//
//  The refresh of the live stats and trace after the widget's fixes are merged
//  into the journal. What it leaves behind when it gives up is
//  `HikeRecorderTests+MergeRetry.swift`'s.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import SwiftData
import Testing

extension HikeRecorderTests {

    /// Fixes keep arriving for as long as the refresh runs. The time limit is
    /// the assertion: a refresh that lost its cap
    /// (``HikeRecorder/journalMergeRefreshAttemptLimit``) never returns.
    @Test(
        "a merge refresh stops retrying rather than chasing a moving revision",
        .timeLimit(.minutes(1))
    )
    func journalMergeRefreshIsBounded() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        let journal = try #require(recorder.journal)
        let sessionID = try #require(recorder.sessionID)

        let pressure = Task { @MainActor in
            var latitude = 47.6302
            while !Task.isCancelled {
                clock.advance(by: 30)
                source.deliver(fix(latitude: latitude))
                latitude += 0.0002
                await Task.yield()
            }
        }
        await recorder.refreshLiveStateAfterJournalMerge(
            expectedSessionID: sessionID,
            journal: journal
        )
        pressure.cancel()

        #expect(recorder.phase == .recording)
        #expect(recorder.stats.pointCount >= 1)
    }

    @Test("a merge refresh with no contention rebuilds from the journal")
    func journalMergeRefreshRebuildsLiveState() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 40)
        source.deliver(fix(latitude: 47.6304))
        let journal = try #require(recorder.journal)
        let sessionID = try #require(recorder.sessionID)
        let before = recorder.stats.pointCount

        await recorder.refreshLiveStateAfterJournalMerge(
            expectedSessionID: sessionID,
            journal: journal
        )

        #expect(recorder.stats.pointCount == before)
        #expect(recorder.phase == .recording)
    }
}
