//
//  CommunityShareFormTests.swift
//  OpenHikesTests
//
//  The share form's name and notes, in a window: they start as the hike's own,
//  and from then on only the hiker changes them.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing
import UIKit

/// The hike's screen, cut down to what it does to a form it has opened.
private struct FormProbe: View {
    let hike: Hike
    let transport: StubCommunityTransport
    let store: HikePhotoStore
    let builds: BodyCounter
    let appearances: BodyCounter
    let departures: BodyCounter

    var body: some View {
        builds.record()
        // As the hike's screen does, so that a rename builds the form again.
        _ = hike.displayTitle
        return CommunityShareSheet(hike: hike, line: ShownLine(), transport: transport, store: store)
            .onAppear { appearances.record() }
            .onDisappear { departures.record() }
    }
}

@MainActor
@Suite("Community share form", .timeLimit(.minutes(1)))
struct CommunityShareFormTests {
    private static let name = "Pilis Ridge"
    private static let notes = "Boggy after the second bridge."

    private let container: ModelContainer
    private let hike: Hike
    private let sandbox = PhotoStoreSandbox()
    private let builds = BodyCounter()
    private let appearances = BodyCounter()
    private let departures = BodyCounter()

    init() throws {
        container = try Fixture.modelContainer()
        hike = Fixture.hike(in: container.mainContext, title: Self.name)
        try container.mainContext.save()
    }

    /// The form in a stack, where a screen pushed over it takes it off screen as
    /// one of its own photographs does.
    private func openForm() throws -> (window: HostedWindow, stack: UINavigationController) {
        let probe = FormProbe(
            hike: hike,
            transport: StubCommunityTransport(),
            store: sandbox.store,
            builds: builds,
            appearances: appearances,
            departures: departures
        )
        let stack = UINavigationController(
            // The form keeps the name to publish under in the default storage.
            rootViewController: UIHostingController(
                rootView: probe.modelContainer(container).defaultAppStorage(Scratch.defaults())
            )
        )
        return (try HostedWindow(controller: stack), stack)
    }

    /// What the form's fields show.
    private static func texts(in view: UIView) -> [String] {
        let own = (view as? UITextField)?.text ?? (view as? UITextView)?.text
        return own.map { [$0] } ?? view.subviews.flatMap(texts(in:))
    }

    private static func field(showing text: String, in view: UIView) -> UITextField? {
        if let field = view as? UITextField, field.text == text { return field }
        return view.subviews.lazy.compactMap { field(showing: text, in: $0) }.first
    }

    @Test("the form opens with the hike's name and its notes")
    func opensWithTheHikesOwn() async throws {
        hike.customName = "Pilis with Anna"
        hike.trackDescription = Self.notes

        let (window, _) = try openForm()
        defer { window.dismiss() }

        await window.settle(until: "the fields show what the hike has") {
            Set(Self.texts(in: window.window)).isSuperset(of: ["Pilis with Anna", Self.notes])
        }
    }

    /// The hike changes while the form is off screen, because the form writes
    /// its fields to the hike as it goes: read again, they would say the same.
    @Test("what was typed outlives a photograph opened over the form, and a rename of the hike under it")
    func typingOutlivesASecondAppearance() async throws {
        hike.trackDescription = Self.notes
        let (window, stack) = try openForm()
        defer { window.dismiss() }
        await window.settle(until: "the fields show what the hike has") {
            Set(Self.texts(in: window.window)).isSuperset(of: [Self.name, Self.notes])
        }

        let field = try #require(Self.field(showing: Self.name, in: window.window))
        field.insertText("Autumn")
        let typed = try #require(field.text)
        #expect(typed != Self.name, "precondition: the field took the typing")
        stack.pushViewController(UIViewController(), animated: false)
        await window.settle(until: "the form left what was typed on the hike") { hike.displayTitle == typed }

        let built = builds.count
        hike.customName = "Renamed elsewhere"
        hike.trackDescription = "Described elsewhere"
        stack.popViewController(animated: false)
        await window.settle(until: "the form is back, built again") {
            appearances.count == 2 && builds.count > built
        }

        let shown = Set(Self.texts(in: window.window))
        #expect(shown.isSuperset(of: [typed, Self.notes]), "the fields show \(shown)")
    }

    @Test("a form that nothing was typed in leaves the hike as it was")
    func anUntouchedFormWritesNothing() async throws {
        container.mainContext.autosaveEnabled = false
        let (window, stack) = try openForm()
        defer { window.dismiss() }
        await window.settle(until: "the field shows the hike's name") {
            Self.texts(in: window.window).contains(Self.name)
        }

        stack.pushViewController(UIViewController(), animated: false)
        await window.settle(until: "the form has gone") { departures.count == 1 }

        #expect(hike.customName == nil, "the hike's own title is not a name the hiker gave it")
        #expect(hike.trackDescription == nil)
        #expect(!container.mainContext.hasChanges, "the same value written back is still a sync")
    }
}
