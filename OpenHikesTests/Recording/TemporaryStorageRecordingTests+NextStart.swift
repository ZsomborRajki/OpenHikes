//
//  TemporaryStorageRecordingTests+NextStart.swift
//  OpenHikesTests
//
//  A second recording on such a launch, which would replace the journal the
//  first one is waiting in.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension TemporaryStorageRecordingTests {
    enum Door: CaseIterable {
        case mapButton, recordingScreen, homeScreen, endWalk, recordInstead

        /// The two the hiker answers about a walk under way.
        var endsAWalk: Bool { self == .endWalk || self == .recordInstead }
    }

    private func walkSession(beside recorder: HikeRecorder) -> TrailWalkSession {
        let session = TrailWalkSession(context: recorder.container.mainContext, clock: clock.read) { nil }
        session.hasActiveRecording = { [weak recorder] in recorder?.isActive ?? false }
        return session
    }

    @Test("every way to a new recording says why there is none, and ends no walk for it", arguments: Door.allCases)
    func everyDoorIsRefused(_ door: Door) async throws {
        let (there, id) = try await finishedWalk(.begunThere)
        let starts = source.startCount
        let session = walkSession(beside: there)
        let trail = Fixture.hike(in: there.container.mainContext, title: "Ridge Loop", route: Fixture.outAndBackRoute)
        if door.endsAWalk || door == .homeScreen {
            #expect(session.start(hike: trail, profile: RouteProfile(route: trail.route)))
        }
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(recorder: there, walkSession: session, openRequests: requests)

        switch door {
        case .mapButton: entry.requestRecording()
        case .recordingScreen: entry.requestRecording(fromRecordingScreen: true)
        case .homeScreen: entry.requestFromHomeScreen()
        case .endWalk: entry.endWalkAndRecord()
        case .recordInstead: entry.recordInsteadOfWalk()
        }
        await settleDelegateHop(until: "the screen to be asked for") { sent.received.count == 1 }

        #expect(sent.received == [TrailWidgetDeepLink.recordingURL()])
        #expect(there.phase == .failed(.lastRecordingUnsaved))
        #expect(there.hasScreenToShow)
        #expect(source.startCount == starts)
        #expect(entry.walkAskedAbout == nil)
        if door.endsAWalk { #expect(session.walkUnderWayTitle == trail.displayTitle) }

        // Read and dismissed, and pressed again.
        there.dismissFailure()
        #expect(there.phase == .idle)
        await there.start()
        #expect(there.phase == .failed(.lastRecordingUnsaved))

        _ = try await open(on: .savedHikes)
        #expect(try saved.mainContext.fetch(.init(predicate: #Predicate<Hike> { $0.id == id })).count == 1)
    }

    /// Siri and Shortcuts, *Record Along a Trail* among them, by the first,
    /// Control Center by the second. A walk is not what stands in the way, nor
    /// Precise Location, which would first ask to open the app.
    @Test("an intent is told that the last recording has to be saved first", arguments: [true, false])
    func intentsAreRefused(byControl: Bool) async throws {
        let (there, _) = try await finishedWalk(.takenUpPaused)
        let starts = source.startCount
        source.hasFullAccuracy = false
        let intents = HikeIntentCoordinator(
            recorder: there,
            container: there.container,
            calendar: Calendar(identifier: .gregorian),
            clock: clock.read,
            walkUnderWay: { "Ridge Loop" }
        )

        await #expect(throws: HikeIntentFailure.recording(.lastRecordingUnsaved)) {
            if byControl {
                _ = try await intents.toggleHikeRecording(canPromptForLocation: false)
            } else {
                _ = try await intents.startNeedsForeground()
            }
        }
        await #expect(throws: HikeIntentFailure.recording(.lastRecordingUnsaved)) {
            _ = try await intents.startRecording()
        }

        #expect(source.startCount == starts)
        #expect(journalIsThere)
    }

    /// The alert, the watch and Siri show this one alone.
    @Test("the refusal says the whole of it in its description")
    func refusalIsOneSentence() throws {
        let failure = RecordingFailure.lastRecordingUnsaved
        #expect(try #require(failure.errorDescription).contains("Quit and reopen OpenHikes"))
        #expect(failure.recoverySuggestion == nil)
    }

    @Test("a launch that opened the saved hikes records one walk after another")
    func savedHikesTakeTheNextStart() async throws {
        let recorder = try await open(on: .savedHikes)
        for _ in 0..<2 {
            await recorder.start()
            walkOn(recorder, latitudes: [47.63, 47.631])
            try await recorder.stop()
            #expect(!journalIsThere)
        }
        #expect(try hikes(of: recorder).count == 2)
    }
}
