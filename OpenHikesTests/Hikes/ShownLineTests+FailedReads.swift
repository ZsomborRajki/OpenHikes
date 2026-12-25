//
//  ShownLineTests+FailedReads.swift
//  OpenHikesTests
//
//  A read that fails says nothing of the hike's line, so the screen keeps the
//  one it shows and says that it is owed: nothing is written over it or sent
//  out until a read has succeeded.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension ShownLineTests {
    /// A selected hike with its line on screen, and the store's answers to its
    /// readers.
    private struct Stage {
        let hike: Hike
        let selection: Selection
        let shown: ShownLine
        let fetch: FailingLineFetch
    }

    private func stage(_ title: String) async throws -> Stage {
        let hike = try await saved(title)
        let fetch = FailingLineFetch(failing: [])
        let selection = Self.selection(fetch: fetch.fetch)
        try await select(hike, in: selection)
        let shown = ShownLine()
        shown.show(hike, selection: selection.lines, followedBy: selection.watch)
        await shown.landing?.value
        try #require(shown.isSettled && shown.current?.route == Fixture.ridgeRoute)
        return Stage(hike: hike, selection: selection, shown: shown, fetch: fetch)
    }

    /// Waits until the read that failed, and every look at the line it or the
    /// store watch asked for, are over.
    private func settleFailure(
        in selection: Selection,
        _ what: Comment,
        until hasFailed: @escaping @MainActor () -> Bool
    ) async {
        await settleDelegateHop(until: what) {
            hasFailed() && selection.lines.refreshing == nil && selection.watch.isSettled
        }
    }

    @Test("an edit whose line cannot be read leaves the line before it on screen, unsettled, until it can")
    func aFailedReadAfterAnEditKeepsTheLine() async throws {
        let stage = try await stage("Edited")
        let shown = stage.shown
        stage.fetch.fail(true)
        try write(Self.movedRoute, to: stage.hike)
        await settleFailure(in: stage.selection, "the edited line's read has failed") { shown.isOwed }

        #expect(shown.current?.route == Fixture.ridgeRoute)
        #expect(shown.revision == 0, "nothing to build the screen from again")
        #expect(!shown.isSettled)
        #expect(shown.lineToHandOn == nil, "the edit can have cut off where the walk began")
        let edit = RouteTrimSession.Destination(
            hike: stage.hike,
            context: container.mainContext,
            health: nil,
            line: shown
        )
        #expect(edit.settledLine().isEmpty, "nothing Edit Route could write against")

        stage.fetch.fail(false)
        // As a save to the store asks.
        _ = stage.selection.lines.read(of: stage.hike)
        await landed(on: Self.movedRoute, shown, "the edited line is shown")
        #expect(shown.revision == 1)
        #expect(shown.isSettled)
        #expect(shown.lineToHandOn?.route == Self.movedRoute)
    }

    @Test("a first read that fails shows a line with no points, which nothing takes for the hike's")
    func aFailedFirstReadHasNoLineToKeep() async throws {
        let hike = try await saved("Unread")
        let fetch = FailingLineFetch(failing: [])
        fetch.fail(true)
        let selection = Self.selection(fetch: fetch.fetch)
        try await select(hike, in: selection)
        let shown = ShownLine()
        shown.show(hike, selection: selection.lines, followedBy: selection.watch)
        await settleFailure(in: selection, "the first read has failed") { shown.isOwed }

        #expect(shown.current?.route.isEmpty == true)
        #expect(!shown.isSettled)
        let waiting = Task { await shown.landedLine()?.route }

        fetch.fail(false)
        _ = selection.lines.read(of: hike)
        await landed(on: Fixture.ridgeRoute, shown, "the line is shown")
        #expect(shown.revision == 1)
        #expect(shown.isSettled)
        #expect(await waiting.value == Fixture.ridgeRoute, "work waiting for the line was not handed the empty one")
    }

    @Test("work that wants a line that is owed asks for it again itself")
    func waitingForAnOwedLineAsksForIt() async throws {
        let stage = try await stage("Shared")
        stage.fetch.fail(true)
        try write(Self.movedRoute, to: stage.hike)
        await settleFailure(in: stage.selection, "the edited line's read has failed") { stage.shown.isOwed }

        stage.fetch.fail(false)
        let waiting = Task { await stage.shown.landedLine()?.route }
        defer { waiting.cancel() }
        await landed(on: Self.movedRoute, stage.shown, "the wait's own look has read the line")
        try #require(stage.shown.lineToHandOn != nil)
        #expect(await waiting.value == Self.movedRoute)
    }

    /// Both have no points, and only one of them is an answer.
    @Test("a line with no points that is read after a read that failed is owed no longer")
    func anEmptyLineReadAfterAFailureIsSettled() async throws {
        let hike = try await saved("No Points", route: [])
        let fetch = FailingLineFetch(failing: [])
        fetch.fail(true)
        let selection = Self.selection(fetch: fetch.fetch)
        try await select(hike, in: selection)
        let shown = ShownLine()
        shown.show(hike, selection: selection.lines, followedBy: selection.watch)
        await settleFailure(in: selection, "the first read has failed") { shown.isOwed }

        fetch.fail(false)
        _ = selection.lines.read(of: hike)
        await settleDelegateHop(until: "the line has been read") { shown.isSettled }
        #expect(!shown.isOwed)
        #expect(shown.lineToHandOn?.route.isEmpty == true)
    }

    /// ``SelectedLine/refresh()`` drops a read that failed, so nothing lands:
    /// the line on screen can still be older than the store's.
    @Test("a look at another save that fails leaves the line unsettled until settling has read it")
    func aFailedRefreshIsNotSettled() async throws {
        let stage = try await stage("Saved Elsewhere")
        let (shown, lines) = (stage.shown, stage.selection.lines)
        stage.fetch.fail(true)
        try await SelectedLineStoreWatchTests.saveElsewhere(stage.hike.id, in: container) { $0.title = "Renamed" }
        await settleFailure(in: stage.selection, "the look at the save has failed") { lines.owesLine }

        #expect(shown.current?.route == Fixture.ridgeRoute)
        #expect(!shown.isSettled)
        #expect(shown.isOwed && shown.lineToHandOn == nil, "the save can have cut off where the walk began")
        await shown.settle()
        #expect(!shown.isSettled, "asked again, and still not read")

        stage.fetch.fail(false)
        await shown.settle()
        #expect(shown.isSettled, "the same line")
        #expect(shown.lineToHandOn?.route == Fixture.ridgeRoute)
        #expect(shown.revision == 0)
    }

    /// With the selection on another hike, the screen's own reader has no line
    /// from before to keep: the screen does.
    @Test("a screen whose own first read fails keeps the line it read through the selection")
    func aFailedOwnReadKeepsTheLine() async throws {
        let hike = try await saved("Shown")
        let next = try await saved("Imported", route: Fixture.loopRoute)
        let selection = Self.selection()
        try await select(hike, in: selection)
        let fetch = FailingLineFetch(failing: [])
        let shown = ShownLine(fetch: fetch.fetch)
        shown.show(hike, selection: selection.lines, followedBy: selection.watch)
        await shown.landing?.value

        try await select(next, in: selection)
        fetch.fail(true)
        shown.show(hike, selection: selection.lines, followedBy: selection.watch)
        await settleDelegateHop(until: "the screen's own read has failed") { shown.isOwed }
        #expect(shown.current?.route == Fixture.ridgeRoute)
        #expect(!shown.isSettled)

        fetch.fail(false)
        shown.show(hike, selection: selection.lines, followedBy: selection.watch)
        await settleDelegateHop(until: "the screen's own read has landed") { shown.isSettled }
        #expect(!shown.isOwed)
        #expect(shown.current?.route == Fixture.ridgeRoute)
        #expect(shown.revision == 0, "the same line")
    }
}
