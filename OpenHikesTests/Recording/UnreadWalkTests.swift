//
//  UnreadWalkTests.swift
//  OpenHikesTests
//
//  A walk left open that the launch could not read, and what the hiker does
//  next: record, press the reminder's Resume, or come back to the app. The
//  recorder and the session are real, joined as the app joins them.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

private struct UnreadableSidecar: Error {}

@Suite("A walk the launch could not read")
final class UnreadWalkTests {
    private let container: ModelContainer
    private let clock = TestClock()
    private let journal = Scratch.path()
    private let requests = HikeOpenRequests()
    private let walked: Hike
    /// The walk as it was found, an hour old and paused.
    private let walk: TrailWalkRecord

    private var context: ModelContext { container.mainContext }

    init() throws {
        container = try Fixture.modelContainer()
        walked = Fixture.hike(in: container.mainContext, title: "Ridge Loop", route: Fixture.outAndBackRoute)
        var found = TrailWalkRecord(
            hikeID: walked.id,
            routeDistanceMeters: walked.distanceMeters,
            startedAt: clock.now.addingTimeInterval(-3600),
            routeRevision: TrailWalkRecord.routeRevision(of: walked.route)
        )
        found.pause(at: clock.now)
        walk = found
        walked.walkInProgress = found
        try container.mainContext.save()
    }

    private func recorder(recovering: Bool = false) -> HikeRecorder {
        Fixture.recorder(in: container, clock: clock, journal: journal, automaticallyRecovers: recovering)
    }

    /// The session of one launch, asking `recorder` what the app's asks it.
    private func session(asking recorder: HikeRecorder, readable: Bool = false) -> TrailWalkSession {
        let session = TrailWalkSession(context: context, clock: clock.read) { [weak recorder] in
            recorder?.currentHike?.id
        }
        session.hasActiveRecording = { [weak recorder] in recorder?.isActive ?? false }
        set(session, readable: readable)
        session.restoreAtLaunch()
        return session
    }

    private func set(_ session: TrailWalkSession, readable: Bool) {
        session.fetchLocalStates = { context in
            guard readable else { throw UnreadableSidecar() }
            return try context.fetch(FetchDescriptor<HikeLocalState>())
        }
    }

    // MARK: Recording

    enum Door: CaseIterable, Sendable { case homeScreen, mapButton, recordingScreen }

    private func press(_ door: Door, on entry: RecordingEntry) {
        switch door {
        case .homeScreen: entry.requestFromHomeScreen()
        case .mapButton: entry.requestRecording()
        case .recordingScreen: entry.requestRecording(fromRecordingScreen: true)
        }
    }

    @Test("a request to record reads it again, and asks before it is ended", arguments: Door.allCases)
    func recordingAsksAboutIt(door: Door) async throws {
        let recorder = recorder()
        let session = session(asking: recorder)
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(recorder: recorder, walkSession: session, openRequests: requests)
        #expect(entry.walkToEnd == nil, "precondition: no button knows of it")
        set(session, readable: true)

        press(door, on: entry)
        await settleDelegateHop(until: "the walk to be asked about") { entry.walkAskedAbout != nil }

        let asked = try #require(entry.walkAskedAbout)
        #expect(asked.trail == walked.displayTitle)
        #expect(!recorder.isActive)

        entry.endAskedWalkAndRecord(asked)
        await settleDelegateHop(until: "the recording's screen to be asked for") { sent.received.count == 1 }
        #expect(recorder.isActive)
        #expect(walked.walkInProgress == nil)
    }

    @Test("one a fix takes up before the press is acted on is asked about")
    func aFixBeforeThePressIsActedOn() async {
        let recorder = recorder()
        let session = session(asking: recorder)
        let entry = RecordingEntry(recorder: recorder, walkSession: session, openRequests: requests)
        let profile = RouteProfile(route: walked.route)

        entry.requestRecording()
        set(session, readable: true)
        session.recordForegroundMatch(hike: walked, profile: profile, distance: profile.distances[1])

        await settleDelegateHop(until: "the walk to be asked about") { entry.walkAskedAbout != nil }
        #expect(!recorder.isActive)
    }

    /// Read twice, it could be unread for the alert's sake and then asked about
    /// under the alert.
    @Test("the Home Screen's request reads it once, whatever alert is up")
    func theHomeScreenReadsItOnce() async throws {
        let recorder = recorder()
        let session = session(asking: recorder)
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(recorder: recorder, walkSession: session, openRequests: requests)
        var reads = 0
        session.fetchLocalStates = { context in
            reads += 1
            guard reads > 1 else { throw UnreadableSidecar() }
            return try context.fetch(FetchDescriptor<HikeLocalState>())
        }

        entry.requestFromHomeScreen(underAlert: true)
        await settleDelegateHop(until: "the recording's screen to be asked for") { sent.received.count == 1 }

        #expect(reads == 1)
        #expect(entry.walkAskedAbout == nil)
        #expect(recorder.isActive)
    }

    @Test("Siri's Start reads it again, and is refused for it")
    func siriIsRefusedForIt() async {
        let recorder = recorder()
        let session = session(asking: recorder)
        set(session, readable: true)
        let intents = HikeIntentCoordinator(
            recorder: recorder,
            container: container,
            walkUnderWay: { session.walkBesideNewRecording() }
        )

        await #expect(throws: HikeIntentFailure.walking(trail: walked.displayTitle)) {
            try await intents.startRecording()
        }
        #expect(!recorder.isActive)
    }

    @Test("still unread, it lets the recording start, and is left as it is until that is over")
    func theRecordingOutranksIt() async throws {
        let recorder = recorder()
        let session = session(asking: recorder)
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(recorder: recorder, walkSession: session, openRequests: requests)
        entry.requestRecording()
        await settleDelegateHop(until: "the recording's screen to be asked for") { sent.received.count == 1 }
        try #require(recorder.isActive)

        set(session, readable: true)
        let profile = RouteProfile(route: walked.route)
        session.recordForegroundMatch(hike: walked, profile: profile, distance: profile.distances[1])
        #expect(!session.resume())
        session.settleOwedLaunchRestore()
        #expect(session.walkedHikeID == nil)
        #expect(walked.walkInProgress == walk)

        await recorder.discard()
        session.settleOwedLaunchRestore()
        #expect(session.walkedHikeID == walked.id)
        #expect(session.phase == .paused)
    }

    @Test("the launch after leaves it to the recording begun beside it")
    func theNextLaunchLeavesItToo() async throws {
        let first = recorder()
        await first.start()
        try #require(first.isActive)

        let recorder = recorder(recovering: true)
        let session = session(asking: recorder, readable: true)
        #expect(session.walkedHikeID == nil)
        await recorder.settleAutomaticRecovery()
        try #require(recorder.sessionID != nil, "precondition: the recording is taken up")
        session.settleOwedLaunchRestore()
        #expect(session.walkedHikeID == nil)

        await recorder.discard()
        session.settleOwedLaunchRestore()
        #expect(session.walkedHikeID == walked.id)
    }

    /// Every launch looks for a recording, and another phone's draft is a hike
    /// here too.
    @Test("a launch still looking for a recording takes it up when this phone left none", arguments: [false, true])
    func aLaunchWithNothingToRecoverTakesItUp(anotherPhoneRecords: Bool) throws {
        if anotherPhoneRecords {
            _ = Fixture.hike(in: context, title: "Another phone's recording") { $0.isRecording = true }
            try context.save()
        }
        let recorder = recorder(recovering: true)
        try #require(recorder.phase == .recovering)

        #expect(session(asking: recorder, readable: true).walkedHikeID == walked.id)
    }

    // MARK: Resume, and coming back

    /// The button can be what launched the app, whose recorder is then still
    /// looking for a recording.
    @Test("the reminder's Resume takes it up", arguments: [true, false])
    func theRemindersResumeTakesItUp(readable: Bool) async {
        let recorder = recorder(recovering: true)
        let session = session(asking: recorder)
        set(session, readable: readable)
        let actions = MovementReminderActions(
            recording: HikeIntentCoordinator(recorder: recorder, container: container),
            walkSession: session
        )

        await actions.perform(.resume, from: .resumeWalk)

        #expect(session.phase == (readable ? .following : nil))
        #expect(walked.walkInProgress?.phase == (readable ? .following : .paused))
    }

    /// The app can come to the front while the launch still looks for a
    /// recording.
    @Test("coming back to the app takes it up", arguments: [false, true])
    func comingBackTakesItUp(recovering: Bool) async throws {
        // The app's own session reads the machine's clock.
        walked.walkInProgress = TrailWalkRecord(
            hikeID: walked.id,
            routeDistanceMeters: walked.distanceMeters,
            startedAt: .now
        )
        try context.save()
        let tiles = TileSandbox()
        let model = Fixture.appModel(in: container, tiles: tiles, recorder: recorder(recovering: recovering))
        set(model.walkSession, readable: false)
        model.walkSession.restoreAtLaunch()
        try #require(model.walkSession.owesLaunchRestore)
        set(model.walkSession, readable: true)

        model.sceneDidBecomeActive()

        await settleDelegateHop(until: "the walk to be taken up") { model.walkSession.walkedHikeID != nil }
        #expect(model.walkSession.walkedHikeID == walked.id)
        withExtendedLifetime(tiles) { /* the model's tile store, until here */ }
    }
}
