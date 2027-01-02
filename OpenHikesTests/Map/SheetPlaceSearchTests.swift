//
//  SheetPlaceSearchTests.swift
//  OpenHikesTests
//
//  A place search that answers late belongs to the sheet's first screen, and
//  leaves the map alone once the hiker has opened another. Started as the
//  hiker does, with Return in the search field of a hosted sheet.
//

import MapKit
@testable import OpenHikes
import SwiftData
import SwiftUI
import Testing
import UIKit

/// A search that answers once its gate opens.
nonisolated private final class HeldLocalSearch: LocalSearching {
    private let gate: TestGate
    private let answer: any LocalSearching

    init(answer: AnsweringLocalSearch, gate: TestGate) {
        self.answer = answer
        self.gate = gate
    }

    @concurrent
    func start() async throws -> MKLocalSearch.Response {
        await gate.wait()
        return try await answer.start()
    }

    func cancel() { /* answers all the same */ }
}

@MainActor
@Suite("Sheet place search")
struct SheetPlaceSearchTests {
    private final class Heard {
        var failures: [SearchFailure] = []
        /// The sheet's task alone keeps it, so it is gone once the sheet has done
        /// what it does with the answer.
        weak var search: HeldLocalSearch?
    }

    private let container: ModelContainer
    private let model: OpenHikesModel
    private let sandbox = TileSandbox()
    private let presentation = SheetPresentation(detent: .medium)
    private let mapController = MapController()
    private let heard = Heard()
    private let gate = TestGate()

    init() throws {
        container = try Fixture.modelContainer()
        model = Fixture.appModel(in: container, tiles: sandbox)
    }

    private func host(answering answer: AnsweringLocalSearch) throws -> HostedWindow {
        let sheet = MapSheet(
            selectedHike: .constant(nil),
            presentation: presentation,
            highlight: RouteHighlight(),
            walkHighlight: WalkHighlight(),
            mapController: mapController,
            photoCapture: PhotoCaptureController(),
            photoPins: PhotoMapPinController(),
            placePins: TrailPlacePinController(),
            trailMaker: TrailDraftController(),
            onSearchFailed: { [heard] in heard.failures.append($0) },
            makeSearch: { [heard, gate] _ in
                let search = HeldLocalSearch(answer: answer, gate: gate)
                heard.search = search
                return search
            }
        )
        return try HostedWindow(sheet.modelContainer(container).environment(model))
    }

    private static func field(in view: UIView) -> UITextField? {
        if let field = view as? UITextField { return field }
        return view.subviews.lazy.compactMap { field(in: $0) }.first
    }

    /// Types a place and presses Return.
    private func searchForAPlace(in window: HostedWindow) async throws {
        await window.settle(until: "the search field to be up") { Self.field(in: window.window) != nil }
        presentation.searchText = "Chamonix"
        await window.settle(until: "the field to hold the place") {
            Self.field(in: window.window)?.text == "Chamonix"
        }
        let field = try #require(Self.field(in: window.window))
        field.sendActions(for: .primaryActionTriggered)
        await window.settle(until: "the search to be out") { gate.isHolding }
    }

    /// Lets the answer go, and waits until the sheet is through with it.
    private func answerTheSearch(in window: HostedWindow) async {
        gate.open()
        await window.settle(until: "the sheet to be through with the answer") { heard.search == nil }
    }

    @Test("a place found while the sheet's first screen is up moves the map", arguments: [false, true])
    func anAnswerMovesTheMapOnlyFromTheFirstScreen(opensAScreen: Bool) async throws {
        let window = try host(answering: AnsweringLocalSearch(items: [MKMapItem()]))
        defer { window.dismiss() }
        try await searchForAPlace(in: window)
        if opensAScreen { presentation.path = [.totals] }

        await answerTheSearch(in: window)

        #expect((mapController.askedRegion != nil) == !opensAScreen)
        #expect((model.weatherFocus.subject != nil) == !opensAScreen)
        #expect(heard.failures.isEmpty)
    }

    @Test("a place search that fails says so only on the sheet's first screen", arguments: [false, true])
    func aFailureIsToldOnlyOnTheFirstScreen(opensAScreen: Bool) async throws {
        let window = try host(answering: AnsweringLocalSearch(failure: MKError(.serverFailure)))
        defer { window.dismiss() }
        try await searchForAPlace(in: window)
        if opensAScreen { presentation.path = [.totals] }

        await answerTheSearch(in: window)

        #expect(heard.failures == (opensAScreen ? [] : [SearchFailure(reason: .throttled)]))
    }
}
