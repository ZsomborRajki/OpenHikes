//
//  RecordingEntryTests+HomeScreen.swift
//  OpenHikesTests
//
//  The Home Screen's *Record a Hike*, which is the record button pressed over
//  whatever was open, and perhaps before the launch has finished.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

extension RecordingEntryTests {
    @Test("the Home Screen's Record a Hike waits for the launch's recovery before it asks what is recording")
    func homeScreenWaitsForRecovery() async {
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        // As a cold launch reads: live while it looks for a recording to
        // recover, and then not, because there was none.
        var isRecovering = true
        var starts = 0
        let entry = RecordingEntry(
            isLive: { isRecovering },
            start: { _ in starts += 1 },
            settleRecovery: { isRecovering = false },
            openRequests: requests
        )

        entry.requestFromHomeScreen()
        await settleDelegateHop(until: "the screen to be asked for") { sent.received.count == 1 }

        #expect(starts == 1)
        #expect(sent.received.last == TrailWidgetDeepLink.recordingURL())
        #expect(entry.walkAskedAbout == nil)
    }

    @Test("the Home Screen's Record a Hike asks about a walk under way, and starts nothing beside it")
    func homeScreenAsksAboutAWalk() async throws {
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        let walk = WalkIdentity(hikeID: UUID(), startedAt: Date(timeIntervalSince1970: 1_750_000_000))
        var walking: String? = "Ridge Loop"
        var starts = 0
        let entry = RecordingEntry(
            isLive: { false },
            start: { _ in starts += 1 },
            walkUnderWay: { walking },
            endWalk: {
                walking = nil
                return true
            },
            walkIdentity: { walking == nil ? nil : walk },
            openRequests: requests
        )

        entry.requestFromHomeScreen()
        await settleDelegateHop(until: "the walk to be asked about") { entry.walkAskedAbout != nil }

        let asked = try #require(entry.walkAskedAbout)
        #expect(asked == RecordingEntry.AskedWalk(trail: "Ridge Loop", walk: walk))
        #expect(starts == 0)

        entry.endAskedWalkAndRecord(asked)
        await settleDelegateHop(until: "the screen to be asked for") { sent.received.count == 1 }

        #expect(starts == 1)
        #expect(sent.received.count == 1, "asking opened nothing")
    }

    @Test("the Home Screen's Record a Hike asks about no walk beside another question", arguments: [true, false])
    func homeScreenAsksOneQuestionAtATime(isOffTrail: Bool) async {
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        var decisions = 0
        var walking: String?
        let entry = RecordingEntry(
            isLive: { false },
            start: { _ in Issue.record("nothing may record beside the walk") },
            walkUnderWay: { walking },
            takeUpOwedWalk: { walking = "Ridge Loop" },
            // Read in the same turn as the walk is.
            hasFailureToShow: {
                decisions += 1
                return false
            },
            isOffTrailAsked: { isOffTrail },
            openRequests: requests
        )

        entry.requestFromHomeScreen(underAlert: !isOffTrail)
        await settleDelegateHop(until: "the press to be read") { decisions == 1 }

        #expect(entry.walkAskedAbout == nil)
        #expect(sent.received.isEmpty)
    }

    /// An alert that has nothing to do with a walk is answered over the
    /// recording's screen.
    @Test("with no walk under way it records under an alert")
    func homeScreenRecordsUnderAnAlert() async {
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        var starts = 0
        let entry = RecordingEntry(isLive: { false }, start: { _ in starts += 1 }, openRequests: requests)

        entry.requestFromHomeScreen(underAlert: true)
        await settleDelegateHop(until: "the screen to be asked for") { sent.received.count == 1 }

        #expect(starts == 1)
    }

    /// Two presses while the launch is still recovering are two requests
    /// waiting on it, and the first makes the second's recording.
    @Test("two presses begin one recording")
    func homeScreenPressedTwice() async {
        let requests = HikeOpenRequests()
        let sent = FeedReader(requests.links())
        var isLive = false
        var starts = 0
        let entry = RecordingEntry(
            isLive: { isLive },
            start: { _ in
                starts += 1
                isLive = true
            },
            settleRecovery: { await Task.yield() },
            openRequests: requests
        )

        entry.requestFromHomeScreen()
        entry.requestFromHomeScreen()
        await settleDelegateHop(until: "both to ask for the screen") { sent.received.count == 2 }

        #expect(starts == 1)
    }

    @Test("an answer about one walk does not end the walk that replaced it")
    func homeScreenAnswerIsForItsOwnWalk() async throws {
        let startedAt = Date(timeIntervalSince1970: 1_750_000_000)
        var walk = WalkIdentity(hikeID: UUID(), startedAt: startedAt)
        var starts = 0
        var ends = 0
        let entry = RecordingEntry(
            isLive: { false },
            start: { _ in starts += 1 },
            walkUnderWay: { "Ridge Loop" },
            endWalk: {
                ends += 1
                return true
            },
            walkIdentity: { walk },
            openRequests: HikeOpenRequests()
        )
        entry.requestFromHomeScreen()
        await settleDelegateHop(until: "the walk to be asked about") { entry.walkAskedAbout != nil }
        let asked = try #require(entry.walkAskedAbout)

        // The same trail, set out on again while the question was up.
        walk = WalkIdentity(hikeID: walk.hikeID, startedAt: startedAt.addingTimeInterval(60))
        entry.endAskedWalkAndRecord(asked)

        #expect(ends == 0)
        #expect(starts == 0)
    }
}
