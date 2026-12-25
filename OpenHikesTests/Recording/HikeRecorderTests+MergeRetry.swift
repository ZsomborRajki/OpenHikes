//
//  HikeRecorderTests+MergeRetry.swift
//  OpenHikesTests
//
//  What a merge refresh leaves behind when it runs out of attempts
//  (``HikeRecorder/journalMergeRefreshAttemptLimit``). That it ends at all is
//  `HikeRecorderTests+WidgetMerge.swift`'s.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesShared
import SwiftData
import Testing

extension HikeRecorderTests {

    /// A fix accepted during the refresh is told by `acceptedFixRevision`, so
    /// that is what moves here: a delivered fix would change the live stats
    /// too, which have to stay. It moves from inside the journal queue
    /// (``SerialQueueContention``), because every attempt opens by draining it.
    ///
    /// The time limit is an assertion: a refresh that lost its cap never
    /// returns.
    @Test(
        "a refresh that never sees a quiet moment gives up without losing the merge",
        .timeLimit(.minutes(1))
    )
    func journalMergeRefreshGivesUpAndKeepsThePreMergeState() async throws {
        let sharedStore = StubRecordingSharedStateStore()
        let recorder = makeRecorder(sharedStateStore: sharedStore)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 40)
        source.deliver(fix(latitude: 47.6304))
        let sessionID = try #require(recorder.sessionID)
        let journal = try #require(recorder.journal)

        // Each accepted fix schedules a merge of its own. One still in flight
        // could take the staged fix from the merge under test.
        await recorder.pendingFixMergeTask?.value

        // Twenty seconds clear of both live fixes, or it would be dropped as
        // the phone's own (``RecordingPreparation/widgetDuplicateSeconds``).
        await sharedStore.setPendingFixes([
            SharedRecordingFix(
                sessionID: sessionID,
                latitude: 47.6306,
                longitude: 12.86,
                timestamp: clock.now.addingTimeInterval(20),
                horizontalAccuracy: 60
            ),
        ])
        await recorder.sharedStateQueue.drain()
        let liveBefore = recorder.stats.pointCount
        let snapshotsBefore = await sharedStore.savedSnapshots().count

        let contention = SerialQueueContention(on: recorder.journalQueue) {
            recorder.acceptedFixRevision &+= 1
        }
        try await recorder.mergePendingWidgetFixes(for: sessionID)
        contention.stop()
        await recorder.journalQueue.drain()
        await recorder.sharedStateQueue.drain()

        #expect(recorder.stats.pointCount == liveBefore, "the live state kept its pre-merge value")
        #expect(recorder.trace.tail.count == liveBefore, "and so did the line the map is drawing")
        #expect(
            await sharedStore.savedSnapshots().count == snapshotsBefore,
            "the forced snapshot belongs to the success branch, which was never reached"
        )
        #expect(recorder.phase == .recording, "giving up is not a failure state")

        // The widget's fix is on disk, for the next merge or Stop to read.
        let mergedSession = try #require(await journal.loadSession())
        #expect(mergedSession.points.count == liveBefore + 1)

        // The same refresh with nothing moving under it: there was something to
        // adopt.
        await recorder.refreshLiveStateAfterJournalMerge(
            expectedSessionID: sessionID,
            journal: journal
        )
        await recorder.sharedStateQueue.drain()

        #expect(recorder.stats.pointCount == liveBefore + 1)
        #expect(recorder.trace.tail.count == liveBefore + 1)
        #expect(await sharedStore.savedSnapshots().count == snapshotsBefore + 1)
    }
}
