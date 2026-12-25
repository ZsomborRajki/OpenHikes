//
//  HikeRecorderTests+Stop.swift
//  OpenHikesTests
//
//  What a tap on Stop does first, read off a real recording: the rule is
//  ``RecordingStopStep``'s, pinned in `RecordingStopTests.swift`, and these
//  hold the recorder to feeding it the recording as it stands — its kept
//  points, the fixes still on their way to its journal, and what the hiker
//  has put on its draft.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension HikeRecorderTests {
    @Test("a recording still finding GPS is ended by Stop without a question")
    func stopEndsARecordingWithNoFix() async {
        let recorder = makeRecorder()
        await recorder.start()

        #expect(recorder.phase == .waitingForFix)
        #expect(await recorder.settledStopStep() == .endEmpty)
    }

    /// One point is a place, not a line: the save would refuse it.
    @Test("a recording with one point is ended by Stop without a question")
    func stopEndsARecordingWithOnePoint() async {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))

        #expect(recorder.stats.pointCount == 1)
        #expect(await recorder.settledStopStep() == .endEmpty)
    }

    @Test("a recording with a line is asked for its name")
    func stopNamesARecordingWithALine() async {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))

        #expect(recorder.stopStep == .askName)
        #expect(await recorder.settledStopStep() == .askName)
    }

    /// A fix, a pause, and a fix where the walk resumed: two points, and the
    /// one leg between them is the pause, which is neither distance nor trail
    /// — see ``RouteBoundary``. Named and saved, it was a hike of 0 m that
    /// neither the map nor the library drew.
    @Test("a recording whose only leg is a pause is ended by Stop without a question")
    func stopEndsARecordingWhoseOnlyLegIsAPause() async {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        recorder.pause()
        clock.advance(by: 300)
        await recorder.resume()
        source.deliver(fix(latitude: 47.64))

        #expect(recorder.stats.pointCount == 2)
        #expect(recorder.stopStep == .endEmpty, "the live figures")
        #expect(await recorder.settledStopStep() == .endEmpty)
    }

    /// Any number of pieces of one fix each is still no leg walked.
    @Test("a recording of single fixes between pauses is ended by Stop without a question")
    func stopEndsARecordingOfLoneFixes() async {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        for latitude in [47.64, 47.65] {
            recorder.pause()
            clock.advance(by: 300)
            await recorder.resume()
            source.deliver(fix(latitude: latitude))
        }

        #expect(recorder.stats.pointCount == 3)
        #expect(recorder.stopStep == .endEmpty, "the live figures")
        #expect(await recorder.settledStopStep() == .endEmpty)
    }

    /// The photograph has no second copy, and the walk no line to save it on.
    @Test("a photograph on a recording whose only leg is a pause is asked about before it goes")
    func stopAsksAboutAPhotographOnARecordingWhoseOnlyLegIsAPause() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        recorder.pause()
        clock.advance(by: 300)
        await recorder.resume()
        source.deliver(fix(latitude: 47.64))
        let draft = try #require(recorder.currentHike)
        draft.photos = [HikePhoto(capturedAt: clock.now)]

        #expect(recorder.stopStep == .confirmDiscard, "the live figures")
        #expect(await recorder.settledStopStep() == .confirmDiscard)
    }

    /// A pause is not a reason to call a walk empty: one leg walked after it
    /// is a line.
    @Test("a recording with a leg walked after its pause is asked for its name")
    func stopNamesARecordingWalkedAfterAPause() async {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        recorder.pause()
        clock.advance(by: 300)
        await recorder.resume()
        source.deliver(fix(latitude: 47.64))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.641))

        #expect(recorder.stopStep == .askName)
        #expect(await recorder.settledStopStep() == .askName)
    }

    /// The widget's fix is a fix the walk has, waiting in the App Group for
    /// the next merge: with the phone's one it is a line, which `stop()`
    /// merges and saves. Ending the recording on the live count threw both
    /// away.
    @Test("a fix the widget still holds is counted before Stop calls a recording empty")
    func stopCountsTheWidgetsWaitingFix() async throws {
        let sharedStore = StubRecordingSharedStateStore()
        let recorder = makeRecorder(sharedStateStore: sharedStore)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        let sessionID = try #require(recorder.sessionID)
        let journal = try #require(recorder.journal)
        // The merge the fix scheduled, finished before the widget's fix is
        // staged, so the live figures cannot have heard of it below.
        await recorder.pendingFixMergeTask?.value
        // Twenty seconds clear of the phone's, so normalization keeps both.
        await sharedStore.setPendingFixes([
            SharedRecordingFix(
                sessionID: sessionID,
                latitude: 47.6306,
                longitude: 12.86,
                timestamp: clock.now.addingTimeInterval(20),
                horizontalAccuracy: 20
            ),
        ])
        #expect(recorder.stopStep == .endEmpty, "the live figures have one point")

        #expect(await recorder.settledStopStep() == .askName)
        #expect(recorder.phase == .recording, "counting ends nothing")
        #expect(try #require(await journal.loadSession()).points.count == 2)
    }

    /// The widget's fix taken after a Resume, before the phone had one of its
    /// own, is where the walk resumed: the one leg is still the pause.
    /// Merged unmarked, it was a leg walked across the pause, and Stop asked
    /// for a name.
    @Test("a fix the widget took after a resume does not make a line across the pause")
    func stopEndsAPauseOnlyRecordingWithTheWidgetsFixAfterIt() async throws {
        let sharedStore = StubRecordingSharedStateStore()
        let recorder = makeRecorder(sharedStateStore: sharedStore)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        let sessionID = try #require(recorder.sessionID)
        let journal = try #require(recorder.journal)
        await recorder.pendingFixMergeTask?.value
        recorder.pause()
        clock.advance(by: 300)
        await recorder.resume()
        await sharedStore.setPendingFixes([
            SharedRecordingFix(
                sessionID: sessionID,
                latitude: 47.64,
                longitude: 12.86,
                timestamp: clock.now.addingTimeInterval(20),
                horizontalAccuracy: 20
            ),
        ])

        #expect(await recorder.settledStopStep() == .endEmpty)
        let points = try #require(await journal.loadSession()).points
        #expect(points.count == 2, "the widget's fix is merged")
        #expect(points.last?.flags.contains(.resumed) == true)
    }

    /// A fix, Pause, Resume, the widget's fix merged as the run's opener as
    /// the app comes to the front, and then the phone's first fix, some
    /// seconds after the widget's.
    ///
    /// Forty seconds on, the phone's fix walks on from the widget's: marked
    /// as well, it cut that leg as a pause, and Stop ended a walk that had
    /// one. Within five, normalization keeps the phone's fix in the widget's
    /// place, so the phone's must carry the mark, or the walk would cross the
    /// pause.
    @Test(
        "the phone's first fix after a run the widget's fix opened is marked only if it replaces it",
        arguments: [
            (seconds: 40.0, resumes: [false, true, false], step: RecordingStopStep.askName),
            (seconds: 4.0, resumes: [false, true], step: RecordingStopStep.endEmpty),
        ]
    )
    func phoneFixAfterTheWidgetsOpener(
        secondsAfterWidget seconds: Double,
        resumes: [Bool],
        step: RecordingStopStep
    ) async throws {
        let sharedStore = StubRecordingSharedStateStore()
        let recorder = makeRecorder(sharedStateStore: sharedStore)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        let sessionID = try #require(recorder.sessionID)
        let journal = try #require(recorder.journal)
        await recorder.pendingFixMergeTask?.value
        recorder.pause()
        clock.advance(by: 300)
        await recorder.resume()
        clock.advance(by: 20)
        await sharedStore.setPendingFixes([
            SharedRecordingFix(
                sessionID: sessionID,
                latitude: 47.64,
                longitude: 12.86,
                timestamp: clock.now,
                horizontalAccuracy: 20
            ),
        ])
        try await recorder.mergePendingWidgetFixes(for: sessionID)
        clock.advance(by: seconds)
        // About 1.5 m a second on from the widget's fix.
        source.deliver(fix(latitude: 47.64 + seconds * 1.5 / 111_000))

        #expect(await recorder.settledStopStep() == step)
        // A walk the live figures already call one is answered without the
        // journal's queue, so the phone's fix may still be on its way to the
        // file: a loaded runner read two points here.
        await recorder.journalQueue.drain()
        let saved = try #require(await journal.loadSession()).points
        let points = RecordingPreparation.normalizedPoints(saved)
        #expect(points.map { $0.flags.contains(.resumed) } == resumes)
        #expect(points.last?.flags.contains(.widgetSourced) == false, "the phone's fix is kept")
    }

    /// ``RecordingPreparation/prepare(points:startedAt:graph:gapDistances:)``
    /// takes its points in order and each once, and this is what sees to it.
    @Test("a journal out of order, with a widget fix beside the phone's, is saved in order without it")
    func theSavePutsTheJournalInOrder() async throws {
        func point(_ seconds: TimeInterval, flags: RecordingPointFlags = []) -> RecordingPoint {
            RecordingPoint(
                latitude: 47.63 + seconds * 1.5 / 111_000,
                longitude: 12.86,
                timestamp: clock.now.addingTimeInterval(seconds),
                horizontalAccuracy: 8,
                flags: flags
            )
        }
        let session = TrackJournalSession(
            metadata: TrackJournalMetadata(
                sessionID: UUID(),
                startedAt: clock.now,
                endedAt: clock.now.addingTimeInterval(60),
                lastUpdatedAt: clock.now,
                pausedIntervals: []
            ),
            points: [point(40), point(0), point(20), point(22, flags: .widgetSourced), point(20)]
        )

        let prepared = try await makeRecorder().prepareForSave(session)

        #expect(prepared.route == [point(0), point(20), point(40)].map(\.routeCoordinate))
    }

    /// A Resume that Stop overtook can take the end back before Stop reads the
    /// journal. Saved so, the hike would have no walk, and its journal be gone.
    @Test("a session with no end is not saved")
    func aSessionWithNoEndIsRefused() async {
        let session = TrackJournalSession(
            metadata: TrackJournalMetadata(
                sessionID: UUID(),
                startedAt: clock.now,
                endedAt: nil,
                lastUpdatedAt: clock.now,
                pausedIntervals: []
            ),
            points: []
        )

        await #expect(throws: RecordingFailure.save) { _ = try await makeRecorder().prepareForSave(session) }
    }

    @Test("a second tap on Stop while the first is counting is not a second stop")
    func stopIgnoresATapWhileCounting() async {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        recorder.isSettlingStop = true

        #expect(await recorder.settledStopStep() == nil)
        recorder.isSettlingStop = false
        #expect(await recorder.settledStopStep() == .endEmpty)
    }

    @Test("a recording that has ended is not stopped again")
    func stopAsksNothingOfAnEndedRecording() async {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        await recorder.discard()

        #expect(await recorder.settledStopStep() == nil)
    }

    /// Marked at the trailhead, before the walk had gone anywhere.
    @Test("a place on a recording with no line is asked about before it goes")
    func stopAsksAboutAPlaceOnAShortRecording() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        let draft = try #require(recorder.currentHike)
        try HikePlaceChange.add(
            TrailPlace(latitude: 47.63, longitude: 12.86, symbol: .viewpoint),
            to: draft,
            in: container.mainContext
        )

        #expect(await recorder.settledStopStep() == .confirmDiscard)
    }

    /// What Stop then does with it: the recorder is idle again and the draft
    /// row is gone, as after a discard from a pause.
    @Test("ending an empty recording leaves no draft behind")
    func endingAnEmptyRecordingLeavesNothing() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        #expect(await recorder.settledStopStep() == .endEmpty)

        await recorder.discard()

        #expect(recorder.phase == .idle)
        #expect(try context.fetch(FetchDescriptor<Hike>()).isEmpty)
    }
}
