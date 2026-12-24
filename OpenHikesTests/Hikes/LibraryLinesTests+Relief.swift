//
//  LibraryLinesTests+Relief.swift
//  OpenHikesTests
//
//  The climb each hike is sorted by is added up in the read that draws its
//  line, and stored once that read's pass is over: see `HikeListMetrics.swift`.
//
//  A line saved elsewhere, as an edit mirrored in from another device is, wakes
//  the task once, so only the pass it asks for can have stored its climb.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import Testing

extension LibraryLinesTests {
    private struct Refused: Error {}

    /// How near two climbs are to count as one.
    private static let climbTolerance = 0.001

    /// What another writer does to ``climbing(_:)`` of 100 meters.
    enum ReceivedEdit: CaseIterable {
        case heights
        case pause
        case noHeights

        var route: [RouteCoordinate] {
            switch self {
            case .heights: return LibraryLinesTests.climbing(500)
            case .pause:
                var points = LibraryLinesTests.climbing(100)
                points[2].boundary = .paused
                return points
            case .noHeights: return LibraryLinesTests.level
            }
        }

        var climb: Double? {
            switch self {
            case .heights: 500
            case .pause: 50
            case .noHeights: nil
            }
        }
    }

    /// Three points rising `climb` meters in two even steps.
    nonisolated private static func climbing(_ climb: Double) -> [RouteCoordinate] {
        level.enumerated().map { step, point in
            var point = point
            point.elevation = 100 + climb * Double(step) / 2
            return point
        }
    }

    nonisolated private static let south = 47.0
    /// Three points with no heights.
    nonisolated private static let level = (0..<3).map { step in
        RouteCoordinate(latitude: south + Double(step) / 1000, longitude: 19)
    }

    /// Whether the store holds `climb` for `hikeID`, or neither figure for
    /// `nil`.
    private static func stores(_ climb: Double?, for hikeID: UUID, in stage: LibraryLinesStage) -> Bool {
        guard let hike = try? Fixture.hike(hikeID, in: ModelContext(stage.container)) else { return false }
        guard let climb else { return hike.climbMeters == nil && hike.descentMeters == nil }
        return climb.isApproximatelyEqual(to: hike.climbMeters ?? .nan, absoluteTolerance: Self.climbTolerance)
            && hike.descentMeters == 0
    }

    @Test("a pass stores the climb of every line it read, and tells the list once")
    func aPassStoresEveryClimb() async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let count = LibraryLines.batchSize * 2 + 1
        let hikes = (1...count).map { index in
            Fixture.hike(in: main, title: "Trail \(index)", route: Self.climbing(Double(index) * 10))
        }
        _ = Fixture.hike(in: main, title: "No heights", route: Self.level)
        _ = Fixture.hike(in: main, title: "Draft", route: []) { $0.isRecording = true }
        try main.save()
        stage.start()
        defer { stage.stop() }

        await settleDelegateHop(until: "the pass has told the list") { stage.library.reliefRevision > 0 }

        for (index, hike) in hikes.enumerated() {
            #expect(Self.stores(Double(index + 1) * 10, for: hike.id, in: stage))
        }
        let measured = try ModelContext(stage.container).fetch(FetchDescriptor<HikeLocalState>()).map(\.hikeID)
        #expect(Set(measured) == Set(hikes.map(\.id)), "a line with no heights and a draft have no figures")
        #expect(stage.reads.calls.count == 3, "precondition: the pass read more than one batch")
        #expect(stage.library.reliefRevision == 1)
        #expect(stage.reads.count(of: hikes[0].id) == 1, "and read no line twice for it")
    }

    @Test(
        "a line another device changed has its climb replaced, or cleared, saved while the map is up or before",
        arguments: ReceivedEdit.allCases, [true, false]
    )
    func aChangedLineReplacesItsClimb(edit: ReceivedEdit, whileFollowed: Bool) async throws {
        let stage = try LibraryLinesStage(onDisk: true)
        let main = stage.container.mainContext
        let edited = Fixture.hike(in: main, title: "Edited", route: Self.climbing(100))
        let other = Fixture.hike(in: main, title: "Other", route: Self.climbing(70))
        try await RemoteChangeLog.save(main, settling: edited)
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "both climbs are stored") {
            Self.stores(100, for: edited.id, in: stage) && Self.stores(70, for: other.id, in: stage)
        }
        if !whileFollowed { stage.stop() }

        let route = edit.route
        try await SelectedLineStoreWatchTests.saveElsewhere(edited.id, in: stage.container) { hike in
            hike.replaceRoute(with: route)
        }
        if !whileFollowed { stage.start() }

        await settleDelegateHop(until: "the new line's climb is stored") {
            Self.stores(edit.climb, for: edited.id, in: stage)
        }
        #expect(Self.stores(70, for: other.id, in: stage))
        #expect(stage.library.reliefRevision == 2)
    }

    @Test("a read that fails keeps the climb stored, until a read lands")
    func aFailedReadKeepsTheClimb() async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let edited = Fixture.hike(in: main, title: "Edited", route: Self.climbing(100))
        let other = Fixture.hike(in: main, title: "Other", route: Self.climbing(70))
        try main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the climb is stored") { Self.stores(100, for: edited.id, in: stage) }

        // Fails until a read asks for the other hike too.
        stage.reads.answer(edited.id, with: .failed, endedBy: other.id)
        edited.replaceRoute(with: Self.climbing(500))
        let later = Fixture.hike(in: main, title: "Later", route: Self.climbing(30))
        try main.save()
        await settleDelegateHop(until: "the pass that failed has stored what it read") {
            Self.stores(30, for: later.id, in: stage)
        }
        #expect(stage.reads.scriptedAnswers(for: edited.id) >= 1, "precondition: the read failed")
        #expect(Self.stores(100, for: edited.id, in: stage))

        other.replaceRoute(with: Self.climbing(80))
        try main.save()
        await settleDelegateHop(until: "the read that lands stores the new climb") {
            Self.stores(500, for: edited.id, in: stage)
        }
    }

    /// The read is answered with the climb of the line before, as one that had
    /// decoded its route when the new line was saved is.
    @Test("a line saved while it is being read ends on its own climb")
    func aLineSavedWhileItIsReadEndsOnItsClimb() async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let edited = Fixture.hike(in: main, title: "Edited", route: Self.climbing(100))
        try main.save()
        stage.reads.answer(edited.id, with: LibraryLines.lineRead { edited }, reads: 1)
        stage.reads.hold()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the line is being read") { stage.reads.calls.count == 1 }

        edited.replaceRoute(with: Self.climbing(500))
        try main.save()
        stage.reads.release()

        await settleDelegateHop(until: "the new line's climb is stored") {
            Self.stores(500, for: edited.id, in: stage)
        }
        #expect(stage.reads.scriptedAnswers(for: edited.id) == 1, "precondition: the first read was overtaken")
    }

    @Test(
        "a climb the store refuses is stored by one more pass at once, or if that is refused too by the next save's",
        arguments: [1, 2]
    )
    func aRefusedClimbIsStored(refusing: Int) async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let refused = Fixture.hike(in: main, title: "Refused", route: Self.climbing(100))
        try main.save()
        var refusals = 0
        stage.saving = { context in
            guard refusals >= refusing else {
                refusals += 1
                throw Refused()
            }
            try context.save()
        }
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the store has refused the climb") { refusals == refusing }
        if refusing > 1 {
            #expect(stage.library.reliefRevision == 0, "nothing changed for the list to show")
            _ = Fixture.hike(in: main, title: "Later", route: Self.climbing(30))
            try main.save()
        }

        await settleDelegateHop(until: "the climb is stored") { Self.stores(100, for: refused.id, in: stage) }
        #expect(stage.library.retries == 1, "refusals that hold ask for nothing more")
        #expect(stage.library.reliefRevision == 1)
        #expect(stage.reads.count(of: refused.id) == 1, "and the line is not read again for it")
    }

    @Test("a launch that finds every climb already stored writes none, and leaves the list alone")
    func storedClimbsAreNotWrittenAgain() async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let hike = Fixture.hike(in: main, route: Self.climbing(100))
        try main.save()
        #expect(try await HikeListMetrics.fillElevation(for: [hike.id], in: stage.container))
        var writes = 0
        stage.saving = { context in
            writes += 1
            try context.save()
        }
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the line is drawn") { stage.library.line(of: hike.id) != nil }

        // Passes run one at a time, so a climb stored afterwards says the
        // first pass is over.
        let later = Fixture.hike(in: main, title: "Later", route: Self.climbing(30))
        try main.save()
        await settleDelegateHop(until: "a hike saved afterwards has its climb") {
            Self.stores(30, for: later.id, in: stage)
        }
        #expect(writes == 1)
        #expect(stage.library.reliefRevision == 1)
    }

    /// *Edit Route* writes the line and leaves the climb to the read its save
    /// asks for.
    @Test("a climb follows an edit and its revert, and an edit the store refuses leaves it")
    func aClimbFollowsEditRoute() async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let route = Self.climbing(100)
        let hike = Fixture.hike(in: main, route: route)
        try main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the climb is stored") { Self.stores(100, for: hike.id, in: stage) }
        let length = try #require(RouteTrim.distances(along: route).last)
        let cut = try #require(Fixture.edited(route, keeping: 0...length / 2, replacing: route))

        RouteEditSave.write(cut, to: hike, replacing: route, in: main) { _ in throw Refused() }
        #expect(hike.climbMeters == 100)
        #expect(Self.stores(100, for: hike.id, in: stage))

        RouteEditSave.write(cut, to: hike, replacing: route, in: main)
        #expect(hike.climbMeters == 100, "the old climb keeps the hike's place until the new line is read")
        await settleDelegateHop(until: "the cut line's climb is stored") { Self.stores(50, for: hike.id, in: stage) }

        RouteEditSave.revert(hike, from: hike.route, in: main)
        await settleDelegateHop(until: "the whole line's climb is back") { Self.stores(100, for: hike.id, in: stage) }
    }
}
