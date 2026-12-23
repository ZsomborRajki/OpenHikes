//
//  TopEdgeReaderTests.swift
//  OpenHikesTests
//
//  `onTopEdgeChange` feeds `SheetMetrics` at touch frequency while the sheet
//  is dragged.
//

import Foundation
import Observation
@testable import OpenHikes
import RealModule
import SwiftUI
import Testing

/// Collects the edges the modifier reports. A class, so the readings survive
/// the copies SwiftUI makes of the view.
@MainActor
final class TopEdgeRecorder {
    private(set) var edges: [CGFloat] = []

    var count: Int { edges.count }

    var latest: CGFloat? { edges.last }

    /// How wide the probe was last laid out, so a test can tell that the
    /// geometry changed when the edge did not.
    var width: CGFloat?

    func record(_ edge: CGFloat) { edges.append(edge) }
}

/// A stable box for the offset, so the probe can move without the hierarchy
/// around it being rebuilt.
@MainActor
@Observable
final class TopEdgeOffset {
    var points: CGFloat

    init(points: CGFloat) { self.points = points }
}

/// The probe: a strip of fixed height pushed down the screen by `offset`.
private struct TopEdgeProbe: View {
    let recorder: TopEdgeRecorder
    let offset: TopEdgeOffset

    var body: some View {
        VStack(spacing: 0) {
            OffsetSpacer(offset: offset)
            Color.clear
                .frame(height: 40)
                .onTopEdgeChange { edge in recorder.record(edge) }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { recorder.width = $0 }
            Spacer(minLength: 0)
        }
        .ignoresSafeArea()
    }
}

private struct OffsetSpacer: View {
    let offset: TopEdgeOffset

    var body: some View {
        Color.clear.frame(height: offset.points)
    }
}

/// Two views of their own height, stacked. The gap between the two edges is
/// the height the first one came out at.
private struct StackedProbes: View {
    let first: TopEdgeRecorder
    let second: TopEdgeRecorder

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: "first")
                .onTopEdgeChange { edge in first.record(edge) }
            Text(verbatim: "second")
                .onTopEdgeChange { edge in second.record(edge) }
            Spacer(minLength: 0)
        }
        .ignoresSafeArea()
    }
}

@MainActor
@Suite("Top edge reader")
struct TopEdgeReaderTests {
    /// A `.local` frame would read 0 for ever, and the sheet would never move.
    @Test("the top edge is reported in global coordinates once the view is laid out")
    func reportsAnInitialGlobalEdge() async throws {
        let recorder = TopEdgeRecorder()
        let offset = TopEdgeOffset(points: 100)
        let window = try HostedWindow(TopEdgeProbe(recorder: recorder, offset: offset))
        defer { window.dismiss() }

        await window.settle(until: "the first top edge") { recorder.latest != nil }

        let edge = try #require(recorder.latest)
        #expect(edge >= offset.points, "the probe sits below a \(offset.points)pt spacer")
        #expect(edge < HostedWindow.phone.height, "…and inside the window")
    }

    /// A delta, because an absolute number would assert the simulator's
    /// safe-area insets.
    @Test("moving the view moves the reported edge by the same amount")
    func tracksTheEdgeAsItMoves() async throws {
        let recorder = TopEdgeRecorder()
        let offset = TopEdgeOffset(points: 100)
        let window = try HostedWindow(TopEdgeProbe(recorder: recorder, offset: offset))
        defer { window.dismiss() }
        await window.settle(until: "the first top edge") { recorder.latest != nil }
        let before = try #require(recorder.latest)

        let displacement: CGFloat = 160
        offset.points += displacement
        await window.settle(until: "the edge to follow the view") { recorder.latest != before }

        let after = try #require(recorder.latest)
        #expect((after - before).isApproximatelyEqual(to: displacement, absoluteTolerance: 0.5))
    }

    /// The callback writes into an observable, so watching the whole `CGRect`,
    /// which is what the proxy hands over, would write at every change of
    /// geometry. The positive control comes first, so that the silence is that
    /// of a modifier still reporting.
    @Test("geometry that changes without moving the top edge reports nothing")
    func standingStillIsSilent() async throws {
        let recorder = TopEdgeRecorder()
        let offset = TopEdgeOffset(points: 100)
        let window = try HostedWindow(TopEdgeProbe(recorder: recorder, offset: offset))
        defer { window.dismiss() }
        await window.settle(until: "the first top edge") { recorder.latest != nil }

        let before = try #require(recorder.latest)
        offset.points += 40
        await window.settle(until: "the edge to follow the view") { recorder.latest != before }
        let readings = recorder.count
        let edge = try #require(recorder.latest)

        let size = HostedWindow.phone
        for narrower in stride(from: size.width - 40, through: size.width - 160, by: -40) {
            window.window.frame = CGRect(x: 0, y: 0, width: narrower, height: size.height)
            await window.settle(until: "the probe to be laid out \(narrower) points wide") {
                recorder.width == narrower
            }
        }

        #expect(recorder.latest == edge, "precondition: the top edge really did not move")
        #expect(recorder.count == readings, "a view whose top edge held still has nothing to report")

        // The next move is one reading, so none of the widths' came late.
        offset.points += 40
        await window.settle(until: "the edge to follow the view again") { recorder.latest != edge }
        #expect(recorder.count == readings + 1)
    }

    /// A `GeometryReader` used directly is greedy, and would stretch the view
    /// it measures. In `MapSheet` that is a row inside a scrolling stack.
    @Test("reading the edge does not resize the view it is attached to")
    func doesNotChangeLayout() async throws {
        let first = TopEdgeRecorder()
        let second = TopEdgeRecorder()
        let window = try HostedWindow(StackedProbes(first: first, second: second))
        defer { window.dismiss() }

        await window.settle(until: "both probes to report") {
            first.latest != nil && second.latest != nil
        }

        let top = try #require(first.latest)
        let below = try #require(second.latest)
        let heightOfTheFirstProbe = below - top
        #expect(heightOfTheFirstProbe > 0, "the second probe is below the first")
        #expect(
            heightOfTheFirstProbe < 40,
            "a line of text, not a GeometryReader stretched to fill the window"
        )
    }
}
