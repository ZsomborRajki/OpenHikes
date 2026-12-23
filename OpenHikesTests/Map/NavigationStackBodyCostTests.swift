//
//  NavigationStackBodyCostTests.swift
//  OpenHikesTests
//
//  "Navigation stack body cost", split out of
//  SheetPresentationIsolationTests.swift so that a file declares one @Suite.
//  That file's header still holds the context the two share.
//

import Foundation
@testable import OpenHikes
import SwiftData
import SwiftUI
import Testing

/// Builds the stack the way `MapSheet` does, and counts the body passes its
/// enclosing view is charged for — and, so that a count that stays put means
/// something, the passes of the screen the stack pushes.
private struct NavigationStackProbe: View {
    let counter: BodyCounter
    let pushed: PushedScreen
    let presentation: SheetPresentation

    var body: some View {
        counter.record()
        return NavigationStack(path: presentation.pathBinding) {
            Text(verbatim: "root")
                .navigationDestination(for: SheetRoute.self) { _ in
                    PushedProbe(screen: pushed)
                }
        }
    }
}

/// What the screen a push puts up has done: how often it was drawn, and
/// whether it is up now.
private final class PushedScreen {
    let counter = BodyCounter()
    var isUp = false
}

private struct PushedProbe: View {
    let screen: PushedScreen

    var body: some View {
        screen.counter.record()
        return Text(verbatim: "pushed")
            .onAppear { screen.isUp = true }
            .onDisappear { screen.isUp = false }
    }
}

@MainActor
@Suite("Navigation stack body cost")
struct NavigationStackBodyCostTests {
    /// What a push actually costs the view that holds the stack: nothing.
    ///
    /// This expected one pass per push, put down to the stack reading the
    /// binding it was handed while its enclosing body was being evaluated. It
    /// was not the stack. `Binding(get:set:)` calls its getter as it is made,
    /// and ``SheetPresentation/pathBinding`` was first made inside this body,
    /// so that one read of the path made the body a reader of it. Made with
    /// that read untracked, the body reads nothing the stack changes.
    /// Measured against the old binding: a push and a pop cost this body one
    /// pass between them.
    ///
    /// The pushed screen is counted as the precondition rather than as decor:
    /// the path is written from outside the stack, the way a widget tap or a
    /// saved recording writes it, and the screen appearing is the stack
    /// hearing about it through a read of its own. Both directions, so a
    /// reader that lasted past one change is caught as well as one that
    /// does not.
    @Test("a push and a pop cost the view that holds the stack nothing")
    func pushingCostsTheEnclosingBodyNothing() async throws {
        let presentation = SheetPresentation(detent: .large)
        let counter = BodyCounter()
        let pushed = PushedScreen()
        let window = try HostedWindow(
            NavigationStackProbe(counter: counter, pushed: pushed, presentation: presentation)
        )
        defer { window.dismiss() }
        await window.settle(until: "the stack is up") { counter.count > 0 }

        let before = counter.count
        #expect(before > 0, "precondition: the probe rendered at all")

        presentation.path = [.recording]
        await window.settle(until: "the stack pushed the screen the path asked for") {
            pushed.counter.count > 0 && pushed.isUp
        }

        presentation.path = []
        await window.settle(until: "the stack popped the screen") { !pushed.isUp }

        #expect(
            counter.count == before,
            "the stack reads the path through the binding in its own update, so neither a push nor a pop is a pass here"
        )
    }
}
