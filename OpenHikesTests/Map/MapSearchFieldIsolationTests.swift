//
//  MapSearchFieldIsolationTests.swift
//  OpenHikesTests
//
//  Typing in the map's search field must re-run the field and the hikes list,
//  and nothing above them (#1795). The field was a computed property on
//  `MapSheet`, inlined into its body, and the text was read there to hand to
//  `MapSheetHikes`, so every keystroke re-ran the sheet's `NavigationStack`
//  with everything attached to it.
//
//  `typingWakesOnlyTheSearchReaders` in `SheetPresentationIsolationTests`
//  holds the half that is Observation's: a write reaches the readers of the
//  text and none of the root's flags. This holds the half that is SwiftUI's,
//  on a real hosted hierarchy: the real ``MapSearchField`` and
//  ``MapSearchQuery`` under a parent standing in for the sheet, which counts
//  its own passes. `MapSheet` itself needs the whole app model in its
//  environment, so it is the shape that is hosted rather than the sheet.
//
//  The completer is a ``RecordingCompleter``, so nothing here reaches Apple,
//  and the community browser has no transport.
//

import Foundation
import MapKit
@testable import OpenHikes
import SwiftUI
import Testing

/// What the stand-in for the hikes list was last handed, and how often.
@MainActor
private final class QueryLog {
    private(set) var queries: [String] = []

    func record(_ query: String) { queries.append(query) }
}

/// Stands in for `MapSheetHikes`: draws the query it is handed.
private struct HikesListProbe: View {
    let query: String
    let log: QueryLog

    var body: some View {
        log.record(query)
        return Text(verbatim: query)
    }
}

/// The parts a probe of the sheet needs, made once per test.
@MainActor
private struct SearchParts {
    let presentation = SheetPresentation(detent: .large)
    let recorder = RecordingCompleter()
    let completer: SearchCompleter
    let community = CommunityBrowser(transport: nil, blockList: .scratch())
    let sheetPasses = BodyCounter()
    let list = QueryLog()

    init() {
        completer = SearchCompleter(completer: recorder)
    }
}

/// The shape `MapSheet` has now: the field and the list's query each read the
/// text in a view of their own, and this body reads none of it.
private struct IsolatedSheetProbe: View {
    let parts: SearchParts
    @FocusState private var focused: Bool

    var body: some View {
        parts.sheetPasses.record()
        return VStack {
            MapSearchField(
                presentation: parts.presentation,
                completer: parts.completer,
                community: parts.community,
                isFocused: $focused,
                onSubmit: { /* unused */ },
                onClear: { parts.presentation.searchText = "" }
            )
            MapSearchQuery(presentation: parts.presentation) { query in
                HikesListProbe(query: query, log: parts.list)
            }
        }
    }
}

/// The shape it had: the text read in this body to hand to the list, as the
/// computed field's reads were. Here so the count above is seen to fail.
private struct InlineSheetProbe: View {
    let parts: SearchParts

    var body: some View {
        parts.sheetPasses.record()
        return HikesListProbe(query: parts.presentation.searchText, log: parts.list)
    }
}

@MainActor
@Suite("Map search field isolation")
struct MapSearchFieldIsolationTests {
    private static let keystrokes = ["Kön", "Köni", "König", "Königs"]

    /// Built from the host app's own scene, as `SheetQueryIsolationTests`
    /// builds its window: a scene-less window never lays out.
    private func host(_ view: some View) throws -> UIWindow {
        let scene = try #require(
            UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first,
            "app-hosted tests run inside the app, which has a scene"
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func dismiss(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Lays the hosted window out from here, on every look at a condition, as
    /// `HikeTitleEditorIsolationTests` does with its field.
    ///
    /// Left to UIKit's own passes, this window ran every body but, on some
    /// passes, no `onChange` action at all: the list drew "König" and the
    /// field's body ran with it, but the field's `onChange` never fired, and
    /// the completer was still at "Köni" five seconds later, so the test
    /// failed on most runs. A bare `Text` with an `onChange` of its own beside
    /// the field lost exactly the same keystrokes, and typing through the
    /// `UITextField` instead of writing the text lost them too, so it is how
    /// the window is hosted, not the field. Laid out from here, every action
    /// runs.
    private func layOut(_ window: UIWindow) {
        window.rootViewController?.view.setNeedsLayout()
        window.layoutIfNeeded()
    }

    /// Types each keystroke and waits until the list has drawn it.
    private func type(into parts: SearchParts, in window: UIWindow) async {
        for text in Self.keystrokes {
            parts.presentation.searchText = text
            await settleDelegateHop(until: "the list to draw \"\(text)\"") {
                layOut(window)
                return parts.list.queries.last == text
            }
        }
    }

    @Test("typing re-runs the field and the list, and not the sheet around them")
    func typingLeavesTheSheetAlone() async throws {
        let parts = SearchParts()
        let window = try host(IsolatedSheetProbe(parts: parts))
        defer { dismiss(window) }
        await settleDelegateHop(until: "the probe to render") { !parts.list.queries.isEmpty }
        let sheetBefore = parts.sheetPasses.count
        #expect(sheetBefore > 0, "precondition: the probe rendered at all")

        await type(into: parts, in: window)
        await settleDelegateHop(until: "the field to hand the last keystroke to the completer") {
            layOut(window)
            return parts.recorder.fragmentsAsked.last == Self.keystrokes.last
        }
        #expect(
            parts.recorder.fragmentsAsked == Self.keystrokes,
            "every keystroke reaches the completer, none of them dropped on the way"
        )

        #expect(
            parts.sheetPasses.count == sheetBefore,
            "the sheet reads no character of the query, so a keystroke must not re-run it"
        )
    }

    /// The control: the same keystrokes, with the text read in the parent's
    /// body. Without it the count above could be zero for a reason that has
    /// nothing to do with where the text is read.
    @Test("a query read in the sheet's own body re-runs the sheet on every keystroke")
    func inlineReadRerunsTheSheet() async throws {
        let parts = SearchParts()
        let window = try host(InlineSheetProbe(parts: parts))
        defer { dismiss(window) }
        await settleDelegateHop(until: "the probe to render") { !parts.list.queries.isEmpty }
        let sheetBefore = parts.sheetPasses.count

        await type(into: parts, in: window)

        #expect(
            parts.sheetPasses.count >= sheetBefore + Self.keystrokes.count,
            "this is what the sheet paid before the field and the query had views of their own"
        )
    }
}
