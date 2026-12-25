//
//  RecordAlongTrailIntentTests.swift
//  OpenHikesTests
//
//  What *Record Along a Trail* starts and opens, and what it says back. The
//  sentence is asserted where it is built, because the dialog cannot be read out
//  of `perform()`. The recording half is `HikeIntentCoordinatorTests`'.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

@Suite("Recording along a named trail")
struct RecordAlongTrailIntentTests {
    private let container: ModelContainer
    private let source = StubRecordingLocationSource()
    private let recorder: HikeRecorder
    private let requests = HikeOpenRequests()
    private let trail: Hike
    private let intent = RecordAlongTrailIntent()

    init() throws {
        container = try Fixture.modelContainer()
        recorder = Fixture.recorder(in: container, source: source)
        trail = Fixture.hike(in: container.mainContext, title: "Rennsteig")
        try container.mainContext.save()
        intent.hike = HikeEntity(SharedHikeSummary(trail))
    }

    private func perform(storageIsDurable: Bool = true) async throws {
        let coordinator = HikeIntentCoordinator(
            recorder: recorder,
            container: container,
            storageIsDurable: storageIsDurable
        )
        try await HikeIntentContext.$override.withValue(coordinator) {
            try await HikeIntentContext.$openRequestsOverride.withValue(requests) {
                _ = try await intent.perform()
            }
        }
    }

    /// What a root view that comes up now is asked to open.
    private func opened() async -> [TrailWidgetDeepLink.Destination?] {
        let reader = MarkedFeedReader<URL> { requests.links(into: $0) { .message($0) } }
        await reader.drain()
        return reader.received.map(TrailWidgetDeepLink.destination(from:))
    }

    // MARK: - What it does

    /// iOS launches the app in the background to run this, with no view up.
    @Test("the trail is opened in the first view there is, and only there")
    func trailWaitsForAView() async throws {
        let id = trail.id

        try await perform()

        #expect(recorder.isCapturingFixes)
        #expect(await opened() == [.hike(id)])
        #expect(await opened().isEmpty)
    }

    /// Asked for first, the trail would lose the map's selection to the
    /// recording that starts.
    @Test("with a view up, the trail is asked for once the recording has begun")
    func trailComesAfterTheStart() async throws {
        let wasRecording = MarkedFeedReader<Bool> { stream in
            requests.links(into: stream) { [recorder] _ in
                .message(MainActor.assumeIsolated { recorder.currentHike != nil })
            }
        }

        try await perform()
        await wasRecording.drain()

        #expect(wasRecording.received == [true])
    }

    @Test("a recording already under way is refused, and nothing is opened")
    func aSecondStartOpensNothing() async throws {
        await recorder.start()

        await #expect(throws: HikeIntentFailure.alreadyRecording) { try await perform() }

        #expect(await opened().isEmpty)
    }

    @Test("a start that location refuses opens nothing")
    func aFailedStartOpensNothing() async {
        source.authorization = .denied

        await #expect(throws: HikeIntentFailure.recording(.locationDenied)) { try await perform() }

        #expect(await opened().isEmpty)
    }

    /// A shortcut can outlive its hike. The in-memory store a launch falls back
    /// to holds none of them, which does not make this one gone. Asked with
    /// location still to be granted, because nobody is brought into the app first.
    @Test(
        "a trail that is not in the store is not recorded along",
        arguments: [(true, HikeIntentFailure.hikeNotFound), (false, .storage)]
    )
    func aMissingTrailStartsNothing(storageIsDurable: Bool, refusal: HikeIntentFailure) async throws {
        container.mainContext.delete(trail)
        try container.mainContext.save()
        source.authorization = .notDetermined

        await #expect(throws: refusal) { try await perform(storageIsDurable: storageIsDurable) }

        #expect(source.startCount == 0)
        #expect(recorder.phase == .idle)
        #expect(await opened().isEmpty)
    }

    /// The process can stay up for hours, and the hiker who opens the app after
    /// the recording was stopped by voice is not following the trail anymore.
    @Test("the trail of a recording that has ended is not opened, over a new recording either")
    func anEndedRecordingTakesItsTrailWithIt() async throws {
        try await perform()

        await recorder.discard()
        await recorder.start()
        #expect(recorder.isCapturingFixes)

        #expect(await opened().isEmpty)
    }

    // MARK: - What it says

    private static func report(trailName: String? = nil) -> LiveRecordingReport {
        LiveRecordingReport(
            distance: Measurement(value: 0, unit: UnitLength.meters),
            elapsed: 0,
            isPaused: false,
            trailName: trailName,
            isTrailNameStale: false
        )
    }

    @Test("the dialog names the trail the hiker asked for")
    func speaksTheTrailBack() {
        let spoken = RecordAlongTrailIntent.confirmation(
            following: "Rennsteig",
            recording: Self.report()
        )

        #expect(spoken.contains("Rennsteig"))
    }

    @Test("the matched OSM way does not displace the trail that was named")
    func prefersTheNamedTrailOverTheMatchedOne() {
        let spoken = RecordAlongTrailIntent.confirmation(
            following: "Rennsteig",
            recording: Self.report(trailName: "Unnamed Path")
        )

        #expect(spoken.contains("Rennsteig"))
        #expect(!spoken.contains("Unnamed Path"))
    }

    @Test("an unnamed trail falls back to the plain recording confirmation")
    func fallsBackWhenThereIsNoNameToSpeak() {
        let spoken = RecordAlongTrailIntent.confirmation(
            following: "",
            recording: Self.report()
        )

        #expect(spoken == "Recording your hike.")
    }

    @Test("an unnamed trail still speaks a matched way when there is one")
    func usesTheMatchedWayOnlyAsAFallback() {
        let spoken = RecordAlongTrailIntent.confirmation(
            following: "",
            recording: Self.report(trailName: "Rennsteig")
        )

        #expect(spoken == "Recording your hike on Rennsteig.")
    }
}
