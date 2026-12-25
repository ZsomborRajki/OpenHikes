//
//  WalkOrRecordTests.swift
//  OpenHikesTests
//
//  A hiker walks a trail or records one, never both: held with a real recorder
//  and a real walk session, because what can go wrong is where the two meet.
//  The recording screen's Start is a SwiftUI card, so what is held here is
//  ``RecordingEntry``, which it calls, and not the tap.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import SwiftData
import Testing

@Suite("Walk or record")
final class WalkOrRecordTests {
    private let container: ModelContainer
    private let source = StubRecordingLocationSource()
    private let clock = TestClock()
    // periphery:ignore - the strong reference that keeps the recorder alive
    // for the length of the test; never read back.
    private var recorder: HikeRecorder?

    init() throws {
        container = try Fixture.modelContainer()
    }

    private var context: ModelContext { container.mainContext }

    private func makeRecorder() -> HikeRecorder {
        let instance = Fixture.recorder(in: container, source: source, clock: clock)
        recorder = instance
        return instance
    }

    /// What `OpenHikesModel.makeWalkSession` has a session ask the recorder,
    /// without the widget feed and the weather.
    private func walkSession(asking authority: HikeRecorder) -> TrailWalkSession {
        let session = TrailWalkSession(context: context, clock: clock.read) { [weak authority] in
            authority?.currentHike?.id
        }
        session.hasActiveRecording = { [weak authority] in authority?.isActive ?? false }
        session.walkDidStart = { [weak authority] in authority?.letGoOfUnclaimedWalk() }
        return session
    }

    private func trail() -> Hike {
        Fixture.hike(in: context, title: "Ridge Loop", route: Fixture.outAndBackRoute)
    }

    @Test("a draft from another device opens the recording screen idle, and its Start ends a paused walk first")
    func mirroredDraftStartEndsTheWalkFirst() async throws {
        let hikeRecorder = makeRecorder()
        let session = walkSession(asking: hikeRecorder)
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(recorder: hikeRecorder, walkSession: session, openRequests: requests)
        let walked = trail()
        #expect(session.start(hike: walked, profile: RouteProfile(route: walked.route)))
        #expect(session.pause())
        let draft = Fixture.hike(in: context, title: "Another phone's recording") { $0.isRecording = true }
        try context.save()

        // `MapSheet.open(_:)` asks this of the row, and opens the screen.
        #expect(draft.belongsToActiveRecording(currentHikeID: hikeRecorder.currentHike?.id))
        #expect(hikeRecorder.phase == .idle)

        // What has the card draw its menu and not a plain button.
        #expect(entry.walkToEnd == walked.displayTitle)

        // *End Hike and Record*.
        entry.endWalkAndRecord()
        #expect(session.walkUnderWayTitle == nil)
        await settleDelegateHop(until: "the recording's screen to be asked for") { sent.received.count == 1 }

        #expect(hikeRecorder.isActive)
        let started = try #require(hikeRecorder.currentHike)
        #expect(started.id != draft.id, "a recording of this phone's own, not the other's draft")
        #expect(sent.received.last == TrailWidgetDeepLink.recordingURL())
        #expect(!entry.walkEndRefused)
    }

    @Test("recording instead of a walk ends it into the trail's History and begins the recording with it")
    func recordInsteadCarriesTheWalkIntoTheRecording() async throws {
        let hikeRecorder = makeRecorder()
        let session = walkSession(asking: hikeRecorder)
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(recorder: hikeRecorder, walkSession: session, openRequests: requests)
        let walked = trail()
        let profile = RouteProfile(route: walked.route)
        #expect(session.start(hike: walked, profile: profile))
        let startedAt = clock.now
        for point in 0...6 {
            clock.advance(by: 60)
            session.recordForegroundMatch(hike: walked, profile: profile, distance: profile.distances[point])
        }
        clock.advance(by: 180)

        entry.recordInsteadOfWalk()
        await settleDelegateHop(until: "the recording's screen to be asked for") { sent.received.count == 1 }

        #expect(session.walkUnderWayTitle == nil, "the walk is over")
        #expect(walked.walks?.count == 1, "and kept, as an End keeps it")
        #expect(hikeRecorder.isActive)
        let draft = try #require(hikeRecorder.currentHike)
        #expect(draft.id != walked.id, "a hike of its own, not the trail")
        #expect(hikeRecorder.sessionStartedAt == startedAt, "that began when the walk did")
        #expect(hikeRecorder.stats.pointCount > 1)
        #expect(hikeRecorder.stats.distanceMeters.isApproximatelyEqual(to: profile.distances[6], absoluteTolerance: 2))
        #expect(!entry.walkEndRefused)
    }

    /// A walk too short for its trail's History is in no row once it has ended,
    /// so a failed start would lose it.
    @Test("a short walk handed to a start that fails is kept for the recording screen's Start")
    func aShortWalkSurvivesAFailedStart() async throws {
        let hikeRecorder = makeRecorder()
        let session = walkSession(asking: hikeRecorder)
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(recorder: hikeRecorder, walkSession: session, openRequests: requests)
        let walked = trail()
        let profile = RouteProfile(route: walked.route)
        #expect(session.start(hike: walked, profile: profile))
        for point in 0...1 {
            clock.advance(by: 60)
            session.recordForegroundMatch(hike: walked, profile: profile, distance: profile.distances[point])
        }
        clock.advance(by: 180)
        source.hasFullAccuracy = false

        entry.recordInsteadOfWalk()
        await settleDelegateHop(until: "the recording's screen to be asked for") { sent.received.count == 1 }
        #expect(hikeRecorder.phase == .failed(.preciseLocationRequired))
        #expect(session.walkUnderWayTitle == nil, "the walk is over")
        #expect(walked.walks?.isEmpty != false, "precondition: too short for the History")
        let kept = try #require(hikeRecorder.unclaimedSeed)

        hikeRecorder.dismissFailure()
        source.hasFullAccuracy = true
        entry.requestRecording(fromRecordingScreen: true)
        await settleDelegateHop(until: "the screen's Start to be asked for") { sent.received.count == 2 }

        #expect(hikeRecorder.isActive)
        #expect(hikeRecorder.sessionStartedAt == kept.startedAt)
        #expect(hikeRecorder.stats.pointCount == kept.points.count)
    }

    /// A walk adopted at launch has to read its line to hand it over. Where
    /// that fails, the walk's own question is asked again and not the map's
    /// refused End, which would advise an End that carries nothing.
    @Test("a walk whose line cannot be read starts no recording, and asks again")
    func unreadableLineStartsNothing() async {
        let hikeRecorder = makeRecorder()
        let walked = trail()
        let profile = RouteProfile(route: walked.route)
        let opening = walkSession(asking: hikeRecorder)
        #expect(opening.start(hike: walked, profile: profile))
        for point in 0...6 {
            clock.advance(by: 60)
            opening.recordForegroundMatch(hike: walked, profile: profile, distance: profile.distances[point])
        }
        let session = walkSession(asking: hikeRecorder)
        session.restoreAtLaunch()
        await session.lineCheck?.value
        session.lineLooks.fetch = FailingLineFetch(failing: [1]).fetch
        let entry = RecordingEntry(recorder: hikeRecorder, walkSession: session, openRequests: HikeOpenRequests())

        session.withdrawOffTrailQuestion()
        entry.recordInsteadOfWalk()
        await settleDelegateHop(until: "the question to be asked again") { session.offTrailQuestion != nil }

        #expect(session.offTrailQuestion?.handOffFailed == true)
        #expect(!entry.walkEndRefused)
        #expect(!hikeRecorder.isActive)
        #expect(session.walkUnderWayTitle == walked.displayTitle)
        #expect(walked.walks?.isEmpty != false)
    }

    /// The totals count a walk for whatever part of its time no clock of a hike
    /// on its ground covers, so the recording's clock has to cover the walk's
    /// to the instant. Stopped before a fix of its own, the recording has only
    /// the carried points for that.
    @Test("the ground handed to a recording is counted once in the library, not once more as the walk")
    func aHandedOverWalkIsCountedOnce() async throws {
        let hikeRecorder = makeRecorder()
        let session = walkSession(asking: hikeRecorder)
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(recorder: hikeRecorder, walkSession: session, openRequests: requests)
        let walked = trail()
        let profile = RouteProfile(route: walked.route)
        #expect(session.start(hike: walked, profile: profile))
        for point in 0...6 {
            // Not a whole number of seconds, so the sums have ulps to lose.
            clock.advance(by: 61.3)
            session.recordForegroundMatch(hike: walked, profile: profile, distance: profile.distances[point])
        }
        // And a long lunch, which adds more to lose in the sums.
        #expect(session.pause())
        clock.advance(by: 3 * 3600 + 0.7)
        #expect(session.resume())
        clock.advance(by: 180)
        entry.recordInsteadOfWalk()
        await settleDelegateHop(until: "the recording's screen to be asked for") { sent.received.count == 1 }
        #expect(walked.walks?.count == 1, "precondition: the walk was kept")

        let recording = try await hikeRecorder.stop()

        let library = try await LibraryTotalsSweep.outings(from: container, asOf: clock.now)
        #expect(library.outings.map(\.hikeID) == [recording.id])
        #expect(library.outings.allSatisfy { !$0.isWalk })

        // Edit Route then keeps only the trail's far end, half a kilometre from
        // anything the walk covered, so where the walk went is not known.
        walked.replaceRoute(with: Array(walked.route[14...19]))
        try context.save()
        let trimmed = try await LibraryTotalsSweep.outings(from: container, asOf: clock.now)
        #expect(trimmed.outings.map(\.hikeID) == [recording.id])
    }

    /// A recorder waiting on its permission prompt, the clearest of the waits a
    /// Start has before its draft exists.
    private func recordingWithoutADraft() async -> HikeRecorder {
        let hikeRecorder = makeRecorder()
        source.authorization = .notDetermined
        await hikeRecorder.start()
        #expect(hikeRecorder.isActive, "precondition: a recording under way")
        #expect(hikeRecorder.currentHike == nil, "precondition: with no draft yet")
        return hikeRecorder
    }

    @Test("a recording still waiting for its draft holds back a walk started by hand")
    func recordingWithoutADraftRefusesAStartByHand() async {
        let session = walkSession(asking: await recordingWithoutADraft())
        let walked = trail()

        #expect(!session.start(hike: walked, profile: RouteProfile(route: walked.route)))
        #expect(session.walkUnderWayTitle == nil)
        #expect(walked.walkInProgress == nil)
    }

    /// The fixes that would start a walk by themselves: see
    /// ``PendingWalkStart``.
    @Test("a recording still waiting for its draft holds back a walk matched fixes would start")
    func recordingWithoutADraftRefusesAStartByFixes() async {
        let session = walkSession(asking: await recordingWithoutADraft())
        let walked = trail()
        let profile = RouteProfile(route: walked.route)

        for point in 0...2 {
            clock.advance(by: 60)
            session.recordForegroundMatch(hike: walked, profile: profile, distance: profile.distances[point])
        }

        #expect(session.walkUnderWayTitle == nil)
        #expect(walked.walkInProgress == nil)
    }

    /// The tests above hand their session the recorder's answer themselves.
    /// This holds the composition root to handing over the same one.
    @Test("the app's walk session asks the recorder whether a recording is under way")
    func composedSessionAsksTheRecorder() async {
        let hikeRecorder = makeRecorder()
        let session = OpenHikesModel.makeWalkSession(
            container,
            BackgroundTrailTracker(
                container: container,
                monitor: StubLocationMonitor(),
                regionMonitor: FakeTrailRegionMonitor(),
                defaults: Scratch.defaults()
            ),
            nil,
            hikeRecorder,
            WeatherManager(widgetPublisher: .inert)
        )
        #expect(!session.isRecording, "precondition: nothing recording")

        source.authorization = .notDetermined
        await hikeRecorder.start()
        #expect(hikeRecorder.currentHike == nil, "precondition: with no draft yet")

        #expect(session.isRecording)
    }
}

// MARK: - A handoff whose start failed

extension WalkOrRecordTests {
    /// Hands a walk over to a start that is refused precise location. Answers
    /// with what the recorder keeps of the walk.
    private func failedHandoff(
        _ hikeRecorder: HikeRecorder,
        session: TrailWalkSession,
        entry: RecordingEntry,
        sent: FeedReader<URL>
    ) async throws -> RecordingSeed {
        let walked = trail()
        let profile = RouteProfile(route: walked.route)
        #expect(session.start(hike: walked, profile: profile))
        for point in 0...6 {
            clock.advance(by: 60)
            session.recordForegroundMatch(hike: walked, profile: profile, distance: profile.distances[point])
        }
        clock.advance(by: 180)
        source.hasFullAccuracy = false
        let asked = sent.received.count
        entry.recordInsteadOfWalk()
        await settleDelegateHop(until: "the recording's screen to be asked for") { sent.received.count == asked + 1 }
        #expect(hikeRecorder.phase == .failed(.preciseLocationRequired))
        hikeRecorder.dismissFailure()
        source.hasFullAccuracy = true
        return try #require(hikeRecorder.unclaimedSeed, "precondition: kept for the retry")
    }

    /// A retry is clocked from the first walk's start, so one made after another
    /// walk would cover that walk too. The library leaves out a walk inside a
    /// counted hike's clock, and its ground would be in no recording.
    @Test("a walk started after a failed handoff lets its walk go, and the screen's Start begins afresh")
    func aLaterWalkLetsAFailedHandoffGo() async throws {
        let hikeRecorder = makeRecorder()
        let session = walkSession(asking: hikeRecorder)
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(recorder: hikeRecorder, walkSession: session, openRequests: requests)
        _ = try await failedHandoff(hikeRecorder, session: session, entry: entry, sent: sent)

        let next = trail()
        let profile = RouteProfile(route: next.route)
        #expect(session.start(hike: next, profile: profile))
        #expect(hikeRecorder.unclaimedSeed == nil, "let go of as the next walk started")
        for point in 0...6 {
            clock.advance(by: 60)
            session.recordForegroundMatch(hike: next, profile: profile, distance: profile.distances[point])
        }
        session.end()
        #expect(next.walks?.count == 1, "precondition: the next walk is in its trail's History")

        entry.requestRecording(fromRecordingScreen: true)
        await settleDelegateHop(until: "the screen's Start to be asked for") { sent.received.count == 2 }

        #expect(hikeRecorder.isActive)
        #expect(hikeRecorder.sessionStartedAt == clock.now, "a recording of its own, from now")
        #expect(hikeRecorder.stats.pointCount == 0)
    }

    /// `MapSheet.openRecording()` lets the handoff's walk go as it pushes the
    /// screen. No suite here reaches the push, so this holds what the call does
    /// and not that it is made.
    @Test("the recording screen a draft's row opens begins afresh, not with a failed handoff's walk")
    func aRowsRecordingScreenBeginsAfresh() async throws {
        let hikeRecorder = makeRecorder()
        let session = walkSession(asking: hikeRecorder)
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        let entry = RecordingEntry(recorder: hikeRecorder, walkSession: session, openRequests: requests)
        _ = try await failedHandoff(hikeRecorder, session: session, entry: entry, sent: sent)

        hikeRecorder.letGoOfUnclaimedWalk()
        entry.requestRecording(fromRecordingScreen: true)
        await settleDelegateHop(until: "the screen's Start to be asked for") { sent.received.count == 2 }

        #expect(hikeRecorder.isActive)
        #expect(hikeRecorder.sessionStartedAt == clock.now)
        #expect(hikeRecorder.stats.pointCount == 0)
    }

    /// The tests above hand their session the recorder's hook themselves. This
    /// holds the model, which joins the two, to handing over the same one.
    @Test("the app's model has a walk that starts let go of a failed handoff's walk")
    func theModelLetsAFailedHandoffGoWhenAWalkStarts() async throws {
        let hikeRecorder = makeRecorder()
        let tiles = TileSandbox()
        let model = Fixture.appModel(in: container, tiles: tiles, recorder: hikeRecorder)
        let point = RecordingPoint(
            latitude: 47.63,
            longitude: 12.86,
            timestamp: clock.now.addingTimeInterval(-60),
            horizontalAccuracy: RecordingSeed.carriedAccuracyMeters
        )
        source.hasFullAccuracy = false
        await hikeRecorder.start(carrying: RecordingSeed(startedAt: point.timestamp, points: [point]))
        try #require(hikeRecorder.unclaimedSeed != nil, "precondition: kept for the retry")

        model.walkSession.walkDidStart()

        #expect(hikeRecorder.unclaimedSeed == nil)
        withExtendedLifetime(tiles) { /* the model's tile store, until here */ }
    }
}
