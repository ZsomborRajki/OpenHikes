//
//  CommunityShareFormTests.swift
//  OpenHikesTests
//
//  The share form's name and notes, in a window: they are the hike's own until
//  the hiker changes them, and only what the hiker changed goes back to it.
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
    let line: ShownLine
    let transport: StubCommunityTransport
    let store: HikePhotoStore
    let builds: BodyCounter
    let appearances: BodyCounter
    let departures: BodyCounter

    var body: some View {
        builds.record()
        // As the hike's screen does, so that a rename builds the form again.
        _ = hike.displayTitle
        return CommunityShareSheet(hike: hike, line: line, transport: transport, store: store)
            .onAppear { appearances.record() }
            .onDisappear { departures.record() }
    }
}

@MainActor
@Suite("Community share form", .timeLimit(.minutes(1)))
struct CommunityShareFormTests {
    private static let name = "Pilis Ridge"
    private static let notes = "Boggy after the second bridge."
    private static let otherName = "Renamed elsewhere"
    private static let otherNotes = "Described elsewhere"

    private let container: ModelContainer
    private let hike: Hike
    private let transport = StubCommunityTransport()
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
    private func openForm(
        line: ShownLine = ShownLine()
    ) throws -> (window: HostedWindow, stack: UINavigationController) {
        let probe = FormProbe(
            hike: hike,
            line: line,
            transport: transport,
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
        input(showing: text, in: view) as? UITextField
    }

    /// The field with `text` in it: the notes, which take several lines, are a
    /// text view.
    private static func input(showing text: String, in view: UIView) -> (any UITextInput)? {
        if let field = view as? UITextField, field.text == text { return field }
        if let field = view as? UITextView, field.text == text { return field }
        return view.subviews.lazy.compactMap { input(showing: text, in: $0) }.first
    }

    private static func sendButton(in view: UIView) -> UIBarButtonItem? {
        (view as? UINavigationBar)?.topItem?.trailingItemGroups.first?.barButtonItems.first
            ?? view.subviews.lazy.compactMap(sendButton(in:)).first
    }

    /// The form open on ``name`` and ``notes``, with the field the name is in.
    private func openFilledForm(
        line: ShownLine = ShownLine()
    ) async throws -> (window: HostedWindow, stack: UINavigationController, nameField: UITextField) {
        hike.trackDescription = Self.notes
        let (window, stack) = try openForm(line: line)
        await window.settle(until: "the fields show what the hike has") {
            Set(Self.texts(in: window.window)).isSuperset(of: [Self.name, Self.notes])
        }
        return (window, stack, try #require(Self.field(showing: Self.name, in: window.window)))
    }

    /// What a save from another device does to the hike under the form.
    private func changeElsewhere() {
        hike.customName = Self.otherName
        hike.trackDescription = Self.otherNotes
    }

    private func close(_ stack: UINavigationController, in window: HostedWindow) async {
        let gone = departures.count
        stack.setViewControllers([UIViewController()], animated: false)
        await window.settle(until: "the form has gone") { departures.count > gone }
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
        changeElsewhere()
        stack.popViewController(animated: false)
        await window.settle(until: "the form is back, built again") {
            appearances.count == 2 && builds.count > built
        }

        let shown = Set(Self.texts(in: window.window))
        #expect(shown.isSuperset(of: [typed, Self.otherNotes]), "the fields show \(shown)")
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

    @Test("closing a form that nothing was typed in keeps what another device changed meanwhile")
    func closingKeepsAChangeFromElsewhere() async throws {
        let (window, stack, _) = try await openFilledForm()
        defer { window.dismiss() }

        changeElsewhere()
        await close(stack, in: window)

        #expect(hike.customName == Self.otherName)
        #expect(hike.trackDescription == Self.otherNotes)
    }

    @Test("a name that was typed wins over one from another device, whose notes stand")
    func onlyTheTypedFieldWins() async throws {
        let (window, stack, nameField) = try await openFilledForm()
        defer { window.dismiss() }

        nameField.insertText("Autumn")
        let typed = try #require(nameField.text)
        changeElsewhere()
        await window.settle(until: "the notes are the hike's new ones") {
            Self.texts(in: window.window).contains(Self.otherNotes)
        }
        #expect(nameField.text == typed)
        await close(stack, in: window)

        #expect(hike.customName == typed)
        #expect(hike.trackDescription == Self.otherNotes)
    }

    @Test("a name typed back to what it was leaves another device's new one")
    func typingBackChangesNothing() async throws {
        let (window, stack, nameField) = try await openFilledForm()
        defer { window.dismiss() }

        nameField.insertText("X")
        changeElsewhere()
        await window.settle(until: "the notes are the hike's new ones") {
            Self.texts(in: window.window).contains(Self.otherNotes)
        }
        nameField.deleteBackward()
        #expect(nameField.text == Self.name, "precondition: the field says what it began with")
        await close(stack, in: window)

        #expect(hike.customName == Self.otherName)
    }

    @Test("a field the caret is in keeps its text until the caret leaves it")
    func aFieldInUseIsLeftAlone() async throws {
        let (window, _, nameField) = try await openFilledForm()
        defer { window.dismiss() }
        window.window.makeKey()
        #expect(nameField.becomeFirstResponder(), "precondition: the field takes the caret")
        window.render()

        changeElsewhere()
        await window.settle(until: "the notes are the hike's new ones") {
            Self.texts(in: window.window).contains(Self.otherNotes)
        }
        #expect(nameField.text == Self.name)

        nameField.resignFirstResponder()
        await window.settle(until: "the name is the hike's new one") { nameField.text == Self.otherName }
    }

    @Test("a name typed back after a photograph was looked at goes back onto the hike")
    func typingBackAfterAPhotograph() async throws {
        let (window, stack, nameField) = try await openFilledForm()
        defer { window.dismiss() }

        nameField.insertText("X")
        let typed = nameField.text
        stack.pushViewController(UIViewController(), animated: false)
        await window.settle(until: "the form left what was typed on the hike") { hike.displayTitle == typed }
        stack.popViewController(animated: false)
        await window.settle(until: "the form is back") { appearances.count == 2 }
        let field = try #require(Self.field(showing: typed ?? "", in: window.window))
        field.deleteBackward()
        await close(stack, in: window)

        #expect(hike.displayTitle == Self.name)
    }

    @Test("an emptied name and emptied notes win over new ones from another device")
    func emptiedFieldsWin() async throws {
        let (window, stack, _) = try await openFilledForm()
        defer { window.dismiss() }

        for text in [Self.name, Self.notes] {
            let field = try #require(Self.input(showing: text, in: window.window))
            field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
            field.deleteBackward()
            #expect(!Self.texts(in: window.window).contains(text), "precondition: the field was emptied")
        }
        changeElsewhere()
        await close(stack, in: window)

        #expect(hike.customName == nil, "the hike goes back to its own title")
        #expect(hike.trackDescription == nil)
    }

    @Test("what goes up is what the form shows, not a name that came in behind the caret")
    func sendsWhatTheFormShows() async throws {
        let selection = ShownLineTests.selection()
        let line = ShownLine()
        line.show(hike, selection: selection.lines, followedBy: selection.watch)
        await line.landing?.value
        let (window, _, nameField) = try await openFilledForm(line: line)
        defer { window.dismiss() }
        window.window.makeKey()
        #expect(nameField.becomeFirstResponder(), "precondition: the field takes the caret")
        window.render()
        changeElsewhere()
        await window.settle(until: "the notes are the hike's new ones, and the form can be sent") {
            Self.texts(in: window.window).contains(Self.otherNotes)
                && Self.sendButton(in: window.window)?.isEnabled == true
        }
        #expect(nameField.text == Self.name)

        let send = try #require(Self.sendButton(in: window.window))
        UIApplication.shared.sendAction(try #require(send.action), to: send.target, from: send, for: nil)
        await window.settle(until: "the hike went up") { !transport.recording.submissions.isEmpty }

        let draft = try #require(transport.recording.submissions.first)
        #expect(draft.title == Self.name)
        #expect(draft.trackDescription == Self.otherNotes)
        #expect(hike.displayTitle == Self.name)
    }
}
