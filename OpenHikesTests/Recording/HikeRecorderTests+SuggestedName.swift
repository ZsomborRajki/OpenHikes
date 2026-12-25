//
//  HikeRecorderTests+SuggestedName.swift
//  OpenHikesTests
//
//  What a finished recording is called once the live matcher has said which
//  trails it was on: see ``RecordingTitle`` and `HikeRecorder+PlaceName.swift`.
//
//  Each trail is published as a live match publishes it, through
//  ``HikeRecorder/applyCurrentTrail(_:isCurrent:)``, and again before every
//  fix, because a recorder without a graph provider blanks the trail after each
//  one it accepts. A provider would match on a task of its own, and the answer
//  would hang on its timing.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeRecorderTests {
    /// Walks to `latitude` along `trailName` and lets a minute pass; a
    /// thousandth of a degree is roughly 111 m.
    ///
    /// The trail is published *before* the fix, because the metres a fix adds
    /// are credited to the trail the matcher had already named.
    func walk(
        _ recorder: HikeRecorder,
        to latitude: Double,
        on trailName: String?,
        longitude: Double = 12.86
    ) {
        recorder.applyCurrentTrail(
            trailName.map { name in
                RecordingTrailContext(name: name, surface: .gravel, difficulty: .hiking)
            },
            isCurrent: true
        )
        source.deliver(fix(latitude: latitude, longitude: longitude))
        clock.advance(by: 60)
    }

    /// Where the walks below set off from, and the stride they take: some 220 m
    /// of latitude and 150 m of longitude here.
    private static let trailheadLatitude = 47.63
    private static let trailheadLongitude = 12.86
    private static let stride = 0.002

    private func walk(
        _ recorder: HikeRecorder,
        north: Int,
        east: Int,
        on trailName: String
    ) {
        walk(
            recorder,
            to: Self.trailheadLatitude + Double(north) * Self.stride,
            on: trailName,
            longitude: Self.trailheadLongitude + Double(east) * Self.stride
        )
    }

    /// Walks round a block some 440 m by 300 m and back to where it set off.
    private func walkRoundABlock(_ recorder: HikeRecorder, on trailName: String) {
        let corners = [(0, 0), (1, 0), (2, 0), (2, 1), (2, 2), (1, 2), (0, 2), (0, 1), (0, 0)]
        for (north, east) in corners {
            walk(recorder, north: north, east: east, on: trailName)
        }
    }

    private func walkThereAndBack(_ recorder: HikeRecorder, on trailName: String) {
        for north in [0, 1, 2, 1, 0] {
            walk(recorder, north: north, east: 0, on: trailName)
        }
    }

    /// `trailPart` and the day `recorder`'s walk started: the name of a walk
    /// that has no town.
    private func name(_ trailPart: String, of recorder: HikeRecorder) throws -> String {
        let startedAt = try #require(recorder.sessionStartedAt)
        return trailPart + RecordingTitle.separator + RecordingTitle.day(startedAt)
    }

    @Test("a walk along one trail is offered that trail's name and the day")
    func aWalkAlongOneTrailIsOfferedItsName() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        walk(recorder, to: 47.63, on: "Ridge Path")
        walk(recorder, to: 47.631, on: "Ridge Path")
        walk(recorder, to: 47.632, on: "Ridge Path")
        let offered = try name("Ridge Path", of: recorder)

        #expect(await recorder.suggestedTitle() == offered)
    }

    /// `HikeRecorder+PlaceName.swift` says why the draft keeps its name.
    @Test("the draft is not renamed while the walk is still going")
    func theDraftKeepsItsNameUntilTheWalkEnds() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        walk(recorder, to: 47.63, on: "Ridge Path")
        walk(recorder, to: 47.631, on: "Ridge Path")

        let draft = try #require(recorder.currentHike)
        let offered = try name("Ridge Path", of: recorder)
        #expect(await recorder.suggestedTitle() == offered)
        #expect(draft.title == HikeRecorder.defaultTitle(for: draft.date))
    }

    /// A Stop that showed no name, such as Siri's or the watch's, is named at
    /// the save, in `title`: the field a default lives in.
    @Test("a hike saved with no typed name takes the trail's")
    func savingWithoutANameTakesTheTrails() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        walk(recorder, to: 47.63, on: "Ridge Path")
        walk(recorder, to: 47.631, on: "Ridge Path")
        walk(recorder, to: 47.632, on: "Ridge Path")
        let offered = try name("Ridge Path", of: recorder)

        let hike = try await recorder.stop()

        #expect(hike.title == offered)
        #expect(hike.displayTitle == offered)
        #expect(hike.customName == nil, "nobody typed this name")
    }

    /// The typed name lands in `customName`, and the trail stays under it as the
    /// title the app chose.
    @Test("a name the hiker typed wins over the trail's")
    func aTypedNameWins() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        walk(recorder, to: 47.63, on: "Ridge Path")
        walk(recorder, to: 47.631, on: "Ridge Path")
        walk(recorder, to: 47.632, on: "Ridge Path")
        let offered = try name("Ridge Path", of: recorder)

        let hike = try await recorder.stop(customName: "Sunday Walk")

        #expect(hike.displayTitle == "Sunday Walk")
        #expect(hike.title == offered)
    }

    /// Ground the matcher had no name for counts against the trail's share:
    /// here four fifths of the walk.
    @Test("a walk that mostly left the trail keeps the time of day in its name")
    func aWalkThatLeftTheTrailKeepsTheDate() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        walk(recorder, to: 47.63, on: "Ridge Path")
        walk(recorder, to: 47.631, on: "Ridge Path")
        walk(recorder, to: 47.633, on: nil)
        walk(recorder, to: 47.635, on: nil)

        #expect(await recorder.suggestedTitle() == nil)
        let hike = try await recorder.stop()
        #expect(hike.title == HikeRecorder.defaultTitle(for: hike.date))
    }

    @Test("a walk the matcher never named keeps the time of day in its name")
    func anUnmatchedWalkKeepsTheDate() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))

        #expect(await recorder.suggestedTitle() == nil)
        let hike = try await recorder.stop()
        #expect(hike.title == HikeRecorder.defaultTitle(for: hike.date))
    }

    @Test("a walk round a trail and back to its start is offered a loop")
    func aWalkRoundATrailIsOfferedALoop() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        walkRoundABlock(recorder, on: "Ridge Path")
        let offered = try name("Ridge Path Loop", of: recorder)

        #expect(await recorder.suggestedTitle() == offered)
    }

    @Test("a walk up a trail and back down it is not called a loop")
    func aWalkThereAndBackIsNotALoop() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        walkThereAndBack(recorder, on: "Ridge Path")
        let offered = try name("Ridge Path", of: recorder)

        #expect(await recorder.suggestedTitle() == offered)
    }

    /// Up the trail, carried two blocks east while paused, and down another way
    /// to the start. The line on the map is joined across the pause, and read
    /// as one it is the block walked round.
    @Test("a walk a pause carried somewhere else is not called a loop")
    func aWalkCarriedInAPauseIsNotALoop() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        for north in [0, 1, 2] {
            walk(recorder, north: north, east: 0, on: "Ridge Path")
        }
        recorder.pause()
        await recorder.resume()
        for (north, east) in [(2, 2), (1, 2), (0, 2), (0, 1), (0, 0)] {
            walk(recorder, north: north, east: east, on: "Ridge Path")
        }
        let offered = try name("Ridge Path", of: recorder)

        #expect(await recorder.suggestedTitle() == offered)
        let hike = try await recorder.stop()
        #expect(hike.title == offered, "nor from its saved line")
    }

    /// A Stop that showed no name reads the shape off the saved line.
    @Test("a loop saved with no name shown is named a loop from its saved line")
    func aLoopSavedUnshownIsNamedALoop() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        walkRoundABlock(recorder, on: "Ridge Path")
        let offered = try name("Ridge Path Loop", of: recorder)

        let hike = try await recorder.stop()

        #expect(hike.title == offered)
        #expect(hike.customName == nil, "nobody typed this name")
    }
}
