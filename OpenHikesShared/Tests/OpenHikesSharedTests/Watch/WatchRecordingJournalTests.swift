//
//  WatchRecordingJournalTests.swift
//  OpenHikesSharedTests
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Watch recording journal replay")
struct WatchRecordingJournalTests {
    @Test("A replayed journal is the recording that wrote it")
    func replayMatchesTheLiveAccumulator() throws {
        let (live, entries) = Fixture.recording(steps: 6, pauseAfter: 3)
        let (recovered, validByteCount) = try #require(
            WatchRecoveredRecording.replaying(try Fixture.data(entries))
        )
        #expect(recovered.accumulator == live)
        #expect(recovered.header == Fixture.header)
        #expect(validByteCount == (try Fixture.data(entries)).count)
    }

    @Test("A pause keeps the leg it ended out of the distance")
    func replayedPauseBreaksTheLeg() throws {
        let (live, entries) = Fixture.recording(steps: 6, pauseAfter: 3)
        let recovered = try #require(WatchRecoveredRecording.replaying(try Fixture.data(entries))).recording
        #expect(recovered.accumulator.fixes.filter(\.resumesAfterPause).count == 1)
        #expect(recovered.accumulator.distanceMeters == live.distanceMeters)
        #expect(!recovered.wasPaused)
    }

    @Test("The last thing the hiker did decides whether it was paused")
    func trailingPauseIsRemembered() throws {
        var (_, entries) = Fixture.recording(steps: 3)
        entries.append(.paused(Fixture.time(step: 4)))
        let recovered = try #require(WatchRecoveredRecording.replaying(try Fixture.data(entries))).recording
        #expect(recovered.wasPaused)
        #expect(recovered.lastRecordedAt == Fixture.time(step: 4))
    }

    @Test("Half a line at the end is dropped, and everything before it kept")
    func tornTailIsCutOff() throws {
        let (_, entries) = Fixture.recording(steps: 4)
        let whole = try Fixture.data(entries)
        let torn = try WatchRecordingJournalEntry.fix(Fixture.fix(step: 5)).line()
        let data = whole + torn.prefix(torn.count / 2)

        let (recovered, validByteCount) = try #require(WatchRecoveredRecording.replaying(data))
        #expect(recovered.accumulator.fixes.count == 5)
        #expect(validByteCount == whole.count)
    }

    @Test("Nothing after an undecodable line is trusted")
    func replayStopsAtTheFirstBadLine() throws {
        let (_, entries) = Fixture.recording(steps: 4)
        let head = try Fixture.data(Array(entries.prefix(3)))
        let tail = try Fixture.data(Array(entries.dropFirst(3)))
        let data = head + Data("not json\n".utf8) + tail

        let (recovered, validByteCount) = try #require(WatchRecoveredRecording.replaying(data))
        #expect(recovered.accumulator.fixes.count == 2)
        #expect(validByteCount == head.count)
    }

    @Test("A journal without its header is not a recording")
    func headerlessJournalIsRefused() throws {
        let (_, entries) = Fixture.recording(steps: 3)
        #expect(WatchRecoveredRecording.replaying(try Fixture.data(Array(entries.dropFirst()))) == nil)
        #expect(WatchRecoveredRecording.replaying(Data()) == nil)
    }

    @Test("A second header ends the replay rather than restarting it")
    func secondHeaderEndsTheReplay() throws {
        let (_, entries) = Fixture.recording(steps: 3)
        let data = try Fixture.data(entries + [.began(Fixture.header)] + entries.dropFirst())
        let (recovered, validByteCount) = try #require(WatchRecoveredRecording.replaying(data))
        #expect(recovered.accumulator.fixes.count == 4)
        // The durable prefix ends before the second header, not after it.
        #expect(validByteCount == (try Fixture.data(entries)).count)
    }

    @Test("A journal carried on, once or twice, is one walk under the last session it was given", arguments: 1...2)
    func carriedOnJournalIsOneWalk(times: Int) throws {
        var (live, entries) = Fixture.recording(steps: 3)
        var sessionID = Fixture.header.sessionID
        for time in 1...times {
            sessionID = UUID()
            let stopped = Fixture.time(step: time * 10 - 7)
            entries += [.continued(as: sessionID), .paused(stopped), .resumed(Fixture.time(step: time * 10 - 1))]
            live.pause()
            for step in time * 10...time * 10 + 3 { entries.append(.fix(try #require(Fixture.keep(step, in: &live)))) }
        }

        let data = try Fixture.data(entries)
        let (recovered, validByteCount) = try #require(WatchRecoveredRecording.replaying(data))
        #expect(validByteCount == data.count)
        var header = Fixture.header
        header.sessionID = sessionID
        #expect(recovered.header == header)
        #expect(recovered.accumulator == live)
        let walk = try #require(recovered.finishedWalk())
        #expect(walk.sessionID == sessionID)
        #expect(walk.fixes.count == 4 + times * 4)
        #expect(walk.fixes.filter(\.resumesAfterPause).count == times)
    }

    /// The bytes on a watch that updates in the middle of a recording. All but
    /// the `continued` line are as 1.8.1 writes them.
    @Test("Every kind of line an installed build has written still reads")
    func linesOnDiskStillRead() throws {
        let journal = """
        {"began":{"_0":{"sessionID":"44444444-4444-4444-4444-444444444444","startedAt":721692795,\
        "title":"Thumsee Loop","trailHikeID":"55555555-5555-5555-5555-555555555555"}}}
        {"fix":{"_0":{"elevationMeters":600,"horizontalAccuracy":5,"latitude":47.55,"longitude":12.9,\
        "resumesAfterPause":false,"timestamp":721692800}}}
        {"fix":{"_0":{"horizontalAccuracy":5,"latitude":47.5501,"longitude":12.9,\
        "resumesAfterPause":false,"timestamp":721692808}}}
        {"autoPaused":{"_0":721692808}}
        {"resumed":{"_0":721692900}}
        {"fix":{"_0":{"horizontalAccuracy":5,"latitude":47.5502,"longitude":12.9,\
        "resumesAfterPause":true,"timestamp":721692908}}}
        {"continued":{"as":"66666666-6666-6666-6666-666666666666"}}
        {"paused":{"_0":721692999}}

        """
        let data = Data(journal.utf8)
        let (recovered, validByteCount) = try #require(WatchRecoveredRecording.replaying(data))
        #expect(validByteCount == data.count)
        #expect(recovered.sessionID == UUID(uuidString: "66666666-6666-6666-6666-666666666666"))
        #expect(recovered.header.startedAt == Date(timeIntervalSinceReferenceDate: 721_692_795))
        #expect(recovered.header.title == "Thumsee Loop")
        #expect(recovered.header.trailHikeID == Fixture.header.trailHikeID)
        #expect(recovered.accumulator.fixes.map(\.resumesAfterPause) == [false, false, true])
        #expect(recovered.wasPaused && !recovered.wasAutoPaused)
        #expect(recovered.lastRecordedAt == Date(timeIntervalSinceReferenceDate: 721_692_999))
    }

    @Test("A recovered walk ends at its last durable line, not at the relaunch")
    func finishedWalkEndsWhereTheJournalDoes() throws {
        let (live, entries) = Fixture.recording(steps: 5)
        let recovered = try #require(WatchRecoveredRecording.replaying(try Fixture.data(entries))).recording
        let walk = try #require(recovered.finishedWalk())
        #expect(walk.sessionID == Fixture.header.sessionID)
        #expect(walk.startedAt == Fixture.header.startedAt)
        #expect(walk.endedAt == Fixture.time(step: 5))
        #expect(walk.title == Fixture.header.title)
        #expect(walk.fixes == live.fixes)
    }

    @Test("A journal with one fix in it is not a walk")
    func singleFixIsNotAWalk() throws {
        let (_, entries) = Fixture.recording(steps: 0)
        let recovered = try #require(WatchRecoveredRecording.replaying(try Fixture.data(entries))).recording
        #expect(recovered.finishedWalk() == nil)
    }

    private enum Fixture {
        static let start = Date(timeIntervalSince1970: 1_700_000_000)
        static let header = WatchRecordingJournalHeader(
            sessionID: UUID(uuidString: "44444444-4444-4444-4444-444444444444") ?? UUID(),
            startedAt: start.addingTimeInterval(-5),
            trailHikeID: UUID(uuidString: "55555555-5555-5555-5555-555555555555"),
            title: "Thumsee Loop"
        )

        static func time(step: Int) -> Date {
            start.addingTimeInterval(Double(step) * 8)
        }

        /// About 11 m due north a step, which every gate keeps.
        static func fix(step: Int) -> WatchRecordedFix {
            WatchFixFixture.walkingNorth(step: step, at: time(step: step), elevation: 600 + Double(step) * 2)
        }

        /// A live accumulator and the journal it would have written, with a
        /// pause and a resume after `pauseAfter` when there is one.
        static func recording(
            steps: Int,
            pauseAfter: Int? = nil
        ) -> (WatchWalkAccumulator, [WatchRecordingJournalEntry]) {
            var live = WatchWalkAccumulator()
            var entries: [WatchRecordingJournalEntry] = [.began(header)]
            for step in 0...steps {
                if let kept = keep(step, in: &live) { entries.append(.fix(kept)) }
                if step == pauseAfter {
                    live.pause()
                    entries.append(.paused(time(step: step).addingTimeInterval(1)))
                    entries.append(.resumed(time(step: step).addingTimeInterval(2)))
                }
            }
            return (live, entries)
        }

        /// Offers a step's fix to `live`, and answers it as it was kept.
        static func keep(_ step: Int, in live: inout WatchWalkAccumulator) -> WatchRecordedFix? {
            let fix = fix(step: step)
            live.accept(
                latitude: fix.latitude,
                longitude: fix.longitude,
                timestamp: fix.timestamp,
                horizontalAccuracy: fix.horizontalAccuracy,
                elevationMeters: fix.elevationMeters
            )
            return live.lastFix
        }

        static func data(_ entries: [WatchRecordingJournalEntry]) throws -> Data {
            try entries.reduce(into: Data()) { $0.append(try $1.line()) }
        }
    }
}
