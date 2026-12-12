//
//  LibraryLinesTests+RowLines.swift
//  OpenHikesTests
//
//  A hike's row draws the line the library read for the map, through an
//  object of the hike's own, so a line landing redraws that row and no other.
//  See *The rows draw them too* in `LibraryLines.swift`.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension LibraryLinesTests {
    /// What a row draws of the line the map holds for `hikeID`.
    private static func sketch(of hikeID: UUID, in stage: LibraryLinesStage) -> HikeLineSketch? {
        stage.library.line(of: hikeID).map { HikeLineSketch(outline: $0.runs) }
    }

    @Test("a row that asks before its line is read is handed the line when it lands")
    func aRowLineLandsWhereItWasAskedFor() async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let hike = Fixture.hike(in: main, route: Fixture.loopRoute)
        try main.save()
        let asked = stage.library.rowLine(of: hike.id)
        #expect(asked.sketch == nil, "nothing has been read yet")
        stage.start()
        defer { stage.stop() }

        await settleDelegateHop(until: "the row's line lands") { asked.sketch != nil }
        #expect(stage.library.rowLine(of: hike.id) === asked, "a row keeps the object it was handed")
        #expect(asked.sketch == Self.sketch(of: hike.id, in: stage), "the line the map draws, and no other read")
        #expect(stage.reads.count(of: hike.id) == 1)
    }

    @Test("a row that asks once its line is read has it at once")
    func aRowLineAskedForLaterIsThere() async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let hike = Fixture.hike(in: main, route: Fixture.loopRoute)
        try main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the hike is drawn") { stage.library.line(of: hike.id) != nil }

        let asked = stage.library.rowLine(of: hike.id)

        #expect(asked.sketch != nil)
        #expect(asked.sketch == Self.sketch(of: hike.id, in: stage))
    }

    /// The reason a row has an object of its own: the lines are published
    /// again for every hike that lands, and a row reading them would be
    /// redrawn by each.
    @Test("a line landing redraws its own hike's row, and no other")
    func aLineRedrawsItsOwnRow() async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let edited = Fixture.hike(in: main, title: "Edited")
        let other = Fixture.hike(in: main, title: "Other", route: Fixture.loopRoute)
        try main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "both hikes are drawn") { stage.library.lines.count == 2 }
        let editedLine = stage.library.rowLine(of: edited.id)
        let otherLine = stage.library.rowLine(of: other.id)
        let before = try #require(editedLine.sketch)
        let editedRow = ObservationCounter { _ = stage.library.rowLine(of: edited.id).sketch }
        let otherRow = ObservationCounter { _ = stage.library.rowLine(of: other.id).sketch }

        edited.replaceRoute(with: Fixture.outAndBackRoute)
        let added = Fixture.hike(in: main, title: "Added")
        try main.save()
        await settleDelegateHop(until: "the new line and the new hike are drawn") {
            editedLine.sketch != before && stage.library.line(of: added.id) != nil
        }
        await editedRow.settle()
        await otherRow.settle()

        #expect(editedLine.sketch == Self.sketch(of: edited.id, in: stage))
        #expect(editedRow.count == 1)
        #expect(otherRow.count == 0, "the lines were published again, and its own did not change")
        #expect(otherLine.sketch == Self.sketch(of: other.id, in: stage))
    }

    @Test("a recording's draft has no line for its row until it stops")
    func aDraftHasNoRowLineUntilItStops() async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let finished = Fixture.hike(in: main, title: "Finished")
        let recording = Fixture.hike(in: main, title: "Recording", route: []) { $0.isRecording = true }
        try main.save()
        let draft = stage.library.rowLine(of: recording.id)
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "the finished hike is drawn") { stage.library.line(of: finished.id) != nil }
        #expect(draft.sketch == nil)

        recording.replaceRoute(with: Fixture.ridgeRoute)
        recording.isRecording = false
        try main.save()
        await settleDelegateHop(until: "the finished recording's row has its line") { draft.sketch != nil }
        #expect(draft.sketch == Self.sketch(of: recording.id, in: stage))
    }

    @Test("a deleted hike's row line is emptied, in the object its row holds")
    func aDeletedHikesRowLineIsEmptied() async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let kept = Fixture.hike(in: main, title: "Kept")
        let deleted = Fixture.hike(in: main, title: "Deleted", route: Fixture.loopRoute)
        try main.save()
        stage.start()
        defer { stage.stop() }
        await settleDelegateHop(until: "both hikes are drawn") { stage.library.lines.count == 2 }
        let keptLine = stage.library.rowLine(of: kept.id)
        let deletedLine = stage.library.rowLine(of: deleted.id)
        let deletedID = deleted.id
        #expect(deletedLine.sketch != nil)

        main.delete(deleted)
        try main.save()
        await settleDelegateHop(until: "the deleted hike's row line is emptied") { deletedLine.sketch == nil }

        #expect(stage.library.rowLine(of: deletedID) === deletedLine)
        #expect(keptLine.sketch != nil)
    }
}
