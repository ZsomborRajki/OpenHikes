//
//  HikePlaceEditorPresentationTests.swift
//  OpenHikesTests
//
//  *Edit Place* over a place's screen in a real window: presented again by the
//  host a turn of the phone moves the screen to, and gone with whatever it was
//  editing.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing
import UIKit

/// The sheet's stack, in one of two hosts by the layout, as the map's sheet and
/// its side panel are.
private struct TwoHostsProbe: View {
    let presentation: SheetPresentation

    var body: some View {
        switch presentation.layout {
        case .bottomSheet: StackProbe(presentation: presentation)
        case .sidePanel: StackProbe(presentation: presentation)
        }
    }
}

private struct StackProbe: View {
    let presentation: SheetPresentation

    var body: some View {
        NavigationStack(path: presentation.pathBinding) {
            Text(verbatim: "Library")
                .navigationDestination(for: SheetRoute.self) { route in
                    if case let .place(hike, placeID) = route {
                        HikePlaceView(
                            hike: hike,
                            placeID: placeID,
                            line: ShownLine(),
                            session: presentation.session(for: route) { HikePlaceEditSession() },
                            mapController: MapController()
                        )
                    }
                }
        }
    }
}

private extension HostedWindow {
    /// What is presented, from the bottom up.
    var presented: [UIViewController] {
        Array(sequence(first: root) { $0?.presentedViewController }.compactMap(\.self).dropFirst())
    }

    /// Whether the stack is back at its root with no pop under way. A pop that
    /// outlives its test draws the hike once more, and traps, because the
    /// hike's container has gone with the test.
    var isAtTheRoot: Bool {
        func stack(in controller: UIViewController) -> UINavigationController? {
            controller as? UINavigationController ?? controller.children.lazy.compactMap(stack(in:)).first
        }
        guard let shown = root.flatMap(stack(in:)) else { return false }
        return shown.viewControllers.count == 1 && shown.transitionCoordinator == nil
    }

    /// Whether the form is up and shows `name`.
    func showsForm(named name: String) -> Bool {
        func holds(_ view: UIView) -> Bool {
            (view as? UITextField)?.text == name || view.subviews.contains(where: holds)
        }
        return presented.first.map { holds($0.view) } ?? false
    }
}

@MainActor
@Suite("Edit Place's presentation", .serialized, .timeLimit(.minutes(2)))
struct HikePlaceEditorPresentationTests {
    private static let typed = "Ferry"
    private static let own = TrailPlace(latitude: 47.605, longitude: 12.98, name: "Boathouse", symbol: .shelter)

    private let container: ModelContainer
    private let hike: Hike
    private let presentation = SheetPresentation()
    private let route: SheetRoute

    private var context: ModelContext { container.mainContext }
    private var session: HikePlaceEditSession { presentation.session(for: route) { HikePlaceEditSession() } }

    init() throws {
        container = try Fixture.modelContainer()
        hike = Fixture.hike(in: container.mainContext)
        hike.addPlace(Self.own, in: container.mainContext)
        try container.mainContext.save()
        route = .place(hike, Self.own.id)
    }

    /// The place's screen with the form open and a name typed.
    private func openForm() async throws -> HostedWindow {
        presentation.path = [route]
        let window = try HostedWindow(TwoHostsProbe(presentation: presentation).modelContainer(container))
        let draft = HikePlaceDraft(editing: Self.own)
        draft.name = Self.typed
        session.edit = draft
        await window.settle(until: "the form is up") { window.showsForm(named: Self.typed) }
        return window
    }

    @Test("the other host presents the form again, with what was typed in it")
    func aTurnKeepsTheForm() async throws {
        let window = try await openForm()
        defer { window.dismiss() }
        let draft = session.edit

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            let before = window.presented.first
            presentation.layout = layout
            await window.settle(until: "the new host has the form up") {
                window.presented.first !== before && window.showsForm(named: Self.typed)
            }
            #expect(session.edit === draft, "the old host's going writes no close")
        }

        session.edit = nil
        await window.settle(until: "the form closes") { window.presented.isEmpty }
        #expect(presentation.path == [route], "and leaves the place's screen up")
    }

    @Test("a place removed under the open form takes the form and the screen with it")
    func removingThePlaceClosesTheForm() async throws {
        let window = try await openForm()
        defer { window.dismiss() }
        let opened = session

        hike.removePlace(id: Self.own.id, in: context)
        try context.save()

        await window.settle(until: "the form and the screen have gone") {
            window.presented.isEmpty && presentation.path.isEmpty && window.isAtTheRoot
        }
        #expect(opened.edit == nil)
    }

    @Test("a hike deleted under the open form takes the form with it")
    func deletingTheHikeClosesTheForm() async throws {
        let window = try await openForm()
        defer { window.dismiss() }
        let opened = session
        var selected: Hike? = hike

        // In the order the sheet deletes a hike in.
        hike.resolveDecodedColumns()
        context.delete(hike)
        try context.save()
        SheetRoute.removeHike(hike.id, selectedHike: &selected, from: &presentation.path)

        await window.settle(until: "the form and the screen have gone") {
            window.presented.isEmpty && window.isAtTheRoot
        }
        #expect(opened.edit == nil && presentation.path.isEmpty)
    }
}
