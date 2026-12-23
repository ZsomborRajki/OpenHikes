//
//  SheetSessionTests.swift
//  OpenHikesTests
//
//  The one store ``SheetPresentation`` keeps its screens' objects in: what is
//  kept apart from what, and when each is told to stop. What each real kind
//  keeps through a turn is ``SheetDestinationStateTests``', and what a popped
//  screen's last build draws ``SheetPoppedDestinationTests``'.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Sheet sessions")
struct SheetSessionTests {
    @Test("a session is ended once, as its route leaves the path, and not by a turn or a screen over it")
    func endsOnceWithItsRoute() {
        let presentation = SheetPresentation()
        presentation.path = [.totals]
        let first = presentation.session(for: .totals) { StubSession<Int>() }

        presentation.layout = .sidePanel
        presentation.path.append(.offlineCountries)
        #expect(first.ends == 0, "its route is still on the path")

        presentation.path = []
        #expect(first.ends == 1)
        #expect(presentation.session(for: .totals) { StubSession<Int>() } === first, "for the screen sliding out")

        presentation.path = [.totals]
        let second = presentation.session(for: .totals) { StubSession<Int>() }
        #expect(second !== first && second.ends == 0, "pushing it again starts over")
        #expect(first.ends == 1, "and what a pop ended is not ended again")
    }

    @Test("two kinds on one route, and two specializations of one class, are kept apart and all ended")
    func kindsDoNotTakeEachOthersPlace() {
        let presentation = SheetPresentation()
        presentation.path = [.totals]
        let numbers = presentation.session(for: .totals) { StubSession<Int>() }
        let words = presentation.session(for: .totals) { StubSession<String>() }
        let share = presentation.session(for: .totals) { WalkShareSession() }

        #expect(presentation.session(for: .totals) { StubSession<Int>() } === numbers)
        #expect(presentation.session(for: .totals) { StubSession<String>() } === words)
        #expect(presentation.session(for: .totals) { WalkShareSession() } === share)

        presentation.path = []
        #expect(numbers.ends == 1 && words.ends == 1)
        #expect(presentation.session(for: .totals) { StubSession<Int>() } === numbers)
        #expect(presentation.session(for: .totals) { StubSession<String>() } === words)
    }

    /// `MapSheet` asks while it builds a screen, so an answer that was
    /// observed would run the sheet's body again for every screen.
    @Test("asking for a session publishes nothing, and wakes no body that asked")
    func askingIsUnobserved() async {
        let presentation = SheetPresentation()
        presentation.path = [.totals]
        let asking = ObservationCounter { _ = presentation.session(for: .totals) { StubSession<Int>() } }
        let reading = ObservationCounter {
            _ = presentation.path
            _ = presentation.hasPushedScreen
        }

        _ = presentation.session(for: .totals) { StubSession<String>() }
        await reading.settle()
        #expect(reading.count == 0, "a new session changes nothing a view reads")

        presentation.path.append(.offlineCountries)
        await reading.settle()
        #expect(reading.count == 1, "precondition: the push really did happen")
        #expect(asking.count == 0, "whoever asked read nothing that a push or another session changes")
    }

    @Test("a session can ask for another while it is made")
    func makingOneCanAskForAnother() {
        let presentation = SheetPresentation()
        presentation.path = [.totals]
        var inner: StubSession<String>?
        let outer = presentation.session(for: .totals) {
            inner = presentation.session(for: .totals) { StubSession<String>() }
            return StubSession<Int>()
        }

        #expect(presentation.session(for: .totals) { StubSession<Int>() } === outer)
        #expect(presentation.session(for: .totals) { StubSession<String>() } === inner)
    }

    /// The two that no other suite pops while there is something to stop.
    @Test("Back takes a trim's handles off the map, and closes a summary's own search for photographs")
    func backStopsWhatAScreenLeftRunning() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let walk = HikeWalk(
            hikeID: hike.id,
            startedAt: .now,
            endedAt: .now,
            activeSeconds: 600,
            coveredIntervals: [0, 500],
            furthestDistanceMeters: 500,
            routeDistanceMeters: 1000,
            endReason: .ended
        )
        context.insert(walk)
        walk.hike = hike
        let presentation = SheetPresentation()
        presentation.path = [.hike(hike), .routeEdit(hike), .walk(walk)]
        let trim = presentation.session(for: .routeEdit(hike)) { RouteTrimSession() }
        let discovery = presentation.session(for: .walk(walk)) { PhotoDiscoverySession() }
        let preview = RouteTrimPreview()
        trim.show(on: preview)
        discovery.start()

        presentation.path.removeLast()
        #expect(!discovery.isPresented)
        #expect(preview.session === trim, "its route is still on the path")

        presentation.path.removeLast()
        #expect(trim.isEnded && preview.session == nil)
    }
}

/// Counts what it is told. Generic, because a review's decisions are.
private final class StubSession<Subject>: SheetSession {
    private(set) var ends = 0

    func end() {
        ends += 1
    }
}
