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

    private func perform(on other: HikeRecorder? = nil, storageIsDurable: Bool = true) async throws {
        let coordinator = HikeIntentCoordinator(
            recorder: other ?? recorder,
            container: container,
            storageIsDurable: storageIsDurable,
            openRequests: requests
        )
        try await HikeIntentContext.$override.withValue(coordinator) {
            _ = try await intent.perform()
        }
    }

    /// Reads as a root view that comes up now does.
    private func rootView() -> MarkedFeedReader<URL> {
        MarkedFeedReader { requests.links(into: $0) { .message($0) } }
    }

    private func opened(in view: MarkedFeedReader<URL>) async -> [TrailWidgetDeepLink.Destination?] {
        await view.drain()
        return view.received.map(TrailWidgetDeepLink.destination(from:))
    }

    // MARK: - What it does

    /// iOS launches the app in the background to run this, with no view up.
    @Test("the trail is opened in the first view there is, and only there")
    func trailWaitsForAView() async throws {
        let id = trail.id

        try await perform()

        #expect(recorder.isCapturingFixes)
        #expect(await opened(in: rootView()) == [.hike(id)])
        #expect(await opened(in: rootView()).isEmpty)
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
        let view = rootView()

        await #expect(throws: HikeIntentFailure.alreadyRecording) { try await perform() }

        #expect(await opened(in: view).isEmpty)
    }

    @Test("a start that location refuses opens nothing")
    func aFailedStartOpensNothing() async {
        source.authorization = .denied
        let view = rootView()

        await #expect(throws: HikeIntentFailure.recording(.locationDenied)) { try await perform() }

        #expect(await opened(in: view).isEmpty)
    }

    /// Location's prompt can wait for minutes. The draft's save stands in for it:
    /// it is made inside the start.
    @Test("a trail deleted on another device during the start is not opened, and the recording goes on")
    func aTrailDeletedDuringTheStartIsNotOpened() async throws {
        let id = trail.id
        let other = Fixture.recorder(
            in: container,
            saveModelContext: { [container] context in
                try context.save()
                let elsewhere = ModelContext(container)
                for row in try elsewhere.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })) {
                    elsewhere.delete(row)
                }
                try elsewhere.save()
            },
            source: source
        )

        try await perform(on: other)

        #expect(other.isCapturingFixes)
        #expect(await opened(in: rootView()).isEmpty)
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
        let view = rootView()

        await #expect(throws: refusal) { try await perform(storageIsDurable: storageIsDurable) }

        #expect(source.startCount == 0)
        #expect(recorder.phase == .idle)
        #expect(await opened(in: view).isEmpty)
    }

    /// The process can stay up for hours, and the hiker who opens the app after
    /// the recording was stopped by voice is not following the trail anymore.
    @Test("the trail of a recording that has ended is not opened, over a new recording either")
    func anEndedRecordingTakesItsTrailWithIt() async throws {
        try await perform()

        await recorder.discard()
        await recorder.start()
        #expect(recorder.isCapturingFixes)

        #expect(await opened(in: rootView()).isEmpty)
    }

    /// The coordinator holds the requests, so one that held it back would keep
    /// both until a view read it. Asked of the coordinator itself, because every
    /// task the recorder starts inside `$override` holds the one set there.
    @Test("a trail still waiting for a view does not hold the coordinator that asked for it")
    func aWaitingTrailLetsGoOfTheCoordinator() async throws {
        weak var asked: HikeIntentCoordinator?
        do {
            let coordinator = HikeIntentCoordinator(recorder: recorder, container: container, openRequests: requests)
            asked = coordinator
            _ = try await coordinator.startRecording(alongTrailWithID: trail.id)
        }

        #expect(asked == nil)
        #expect(await opened(in: rootView()) == [.hike(trail.id)])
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
