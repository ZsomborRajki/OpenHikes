//
//  NavigationStackBodyCostTests.swift
//  OpenHikesTests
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
    /// ``SheetPresentation/pathBinding`` says why its first read is untracked.
    /// Tracked, a push and a pop cost this body one pass between them.
    ///
    /// The path is written from outside the stack, as a widget tap writes it, so
    /// the pushed screen appearing is the precondition: the stack heard of it
    /// through a read of its own. Both directions, to catch a body that hears of
    /// one change as well as one that hears of every change.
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
