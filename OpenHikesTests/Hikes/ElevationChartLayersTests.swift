//
//  ElevationChartLayersTests.swift
//  OpenHikesTests
//
//  What keeps ``ElevationChartPlot`` and ``ElevationChartView`` from running
//  while a finger, a fix or a scroll moves something over the plot: the
//  equalities of the plot and of the marks over it, a plot that holds no
//  `Binding`, and an outer view that reads neither the selection nor the
//  tracker.
//
//  A `Binding` held as a stored property is a dynamic property: a write through
//  it runs its holder, equatable, equal and unread as that is, once per write.
//  Measured on a stand-in and on a simulator.
//
//  No test here counts the plot's redraws. A window hosted from this bundle
//  counted the same probe's bodies differently from one run to the next, so
//  that question is `Scripts/render-trace.sh`'s.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

private struct HeldBindingProbe: View {
    // periphery:ignore - read by the mirror, which is the point of it.
    let selection: Binding<Double?>

    var body: some View { Color.clear }
}

private struct HeldSelectionProbe: View {
    // periphery:ignore - read by the mirror, which is the point of it.
    @State private var selection: Double?

    var body: some View { Color.clear }
}

@MainActor
@Suite("Elevation chart layers")
struct ElevationChartLayersTests {
    @Test("the plot holds no binding to the selection")
    func plotHoldsNoBinding() {
        func holdsABinding(_ view: some View) -> Bool {
            Mirror(reflecting: view).children.contains { $0.value is Binding<Double?> }
        }
        #expect(
            holdsABinding(HeldBindingProbe(selection: .constant(nil))),
            "precondition: the mirror sees a binding where one is held"
        )

        let plot = ElevationChartPlot(
            profile: RouteProfile(route: Fixture.ridgeRoute),
            tint: .green,
            shades: [],
            domain: 0...1000,
            tracker: TrackerState(),
            onScrub: { _ in /* no-op */ },
            onScrubbingChanged: { _ in /* no-op */ }
        )
        #expect(!holdsABinding(plot), "a held binding re-runs the plot on every drag event")
    }

    @Test("the plot's equality leaves out what moves, and catches what it draws from")
    func plotEqualityLeavesOutWhatMoves() {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let domain = 0.0...1000.0
        func plot(
            _ profile: RouteProfile,
            domain: ClosedRange<Double>,
            tint: Color = .green,
            shades: [ElevationChartShade] = [],
            tracker: TrackerState = TrackerState()
        ) -> ElevationChartPlot {
            ElevationChartPlot(
                profile: profile,
                tint: tint,
                shades: shades,
                domain: domain,
                tracker: tracker,
                onScrub: { _ in /* no-op */ },
                onScrubbingChanged: { _ in /* no-op */ }
            )
        }
        let base = plot(profile, domain: domain)

        // A tracker of its own, standing somewhere else: one shared by both
        // sides would compare equal even in an equality that read it.
        let tracker = TrackerState()
        tracker.trackerDistance = 500
        tracker.liveTrackerDistance = 250
        #expect(
            base == plot(profile, domain: domain, tracker: tracker),
            "what moves is not what the plot draws"
        )

        #expect(base != plot(profile, domain: domain, tint: .red))
        #expect(base != plot(profile, domain: 0...1200))
        #expect(base != plot(RouteProfile(route: Array(Fixture.ridgeRoute.dropLast())), domain: domain))
        #expect(
            base != plot(profile, domain: domain, shades: [ElevationChartShade(meters: 0...100, shade: .hard)]),
            "the map's colours are part of what the plot draws"
        )
    }

    @Test("the marks' equality leaves out what moves, and catches what they draw from")
    func marksEqualityLeavesOutWhatMoves() {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        func marks(
            _ profile: RouteProfile,
            plot: CGRect = CGRect(x: 40, y: 8, width: 300, height: 170),
            domain: ClosedRange<Double> = 0...1000,
            tint: Color = .green,
            tracker: TrackerState = TrackerState()
        ) -> ElevationChartMarks {
            ElevationChartMarks(
                plot: plot,
                profile: profile,
                tint: tint,
                domain: domain,
                distances: ElevationChartPlot.distanceDomain(of: profile),
                tracker: tracker,
                onScrub: { _ in /* no-op */ },
                onScrubbingChanged: { _ in /* no-op */ }
            )
        }
        let base = marks(profile)

        // A tracker of its own, as for the plot.
        let tracker = TrackerState()
        tracker.trackerDistance = 500
        tracker.liveTrackerDistance = 250
        #expect(base == marks(profile, tracker: tracker), "a tracker's moves reach the marks through Observation")

        #expect(base != marks(profile, plot: CGRect(x: 40, y: 8, width: 280, height: 170)))
        #expect(base != marks(profile, domain: 0...1200))
        #expect(base != marks(profile, tint: .red))
        #expect(base != marks(RouteProfile(route: Array(Fixture.ridgeRoute.dropLast()))))
    }

    /// One plot area, as the overlay read it on three frames of a single sheet
    /// drag on a simulator. Compared exactly, because the last bits are what is
    /// being held.
    @Test("a plot frame that only differs by the noise of reading it is the same frame")
    func plotFrameReadWithNoiseIsTheSameFrame() {
        let atRest = CGRect(x: 0, y: 0, width: 323, height: 182)
        let read = [
            CGRect(x: 0, y: -5.684341886080802e-14, width: 323, height: 182.0000000000001),
            CGRect(x: 3.552713678800501e-15, y: 1.1368683772161603e-13, width: 323, height: 181.9999999999999),
            CGRect(x: -7.105427357601002e-15, y: -1.1368683772161603e-13, width: 322.99999999999994, height: 182),
        ]
        #expect(read.allSatisfy { $0 != atRest }, "precondition: as read, each is a frame of its own")

        #expect(read.allSatisfy { ElevationChartMarks.settled($0) == atRest })
        #expect(ElevationChartMarks.settled(atRest) == atRest, "a frame on the grid is handed on as it is")

        // A move is still a move: by a pixel at 3×, and by less than any
        // display shows.
        let pixel: CGFloat = 1 / 3
        #expect(ElevationChartMarks.settled(atRest.offsetBy(dx: pixel, dy: 0)) != atRest)
        #expect(ElevationChartMarks.settled(atRest.insetBy(dx: 0, dy: 0.01)) != atRest)
    }

    // MARK: The view around the plot

    @Test("the view around the plot keeps no selection of its own")
    func outerViewHoldsNoSelection() {
        // By the type's name, because what backs `@State` is SwiftUI's own
        // business: on iOS 27 it is a `LazyState`, which `is State<Double?>`
        // does not match. The precondition is what notices it moving again.
        func holdsASelection(_ view: some View) -> Bool {
            Mirror(reflecting: view).children.contains { child in
                String(describing: type(of: child.value)).hasSuffix("State<Optional<Double>>")
            }
        }
        #expect(
            holdsASelection(HeldSelectionProbe()),
            "precondition: the mirror sees a selection where one is held"
        )

        let chart = ElevationChartView(
            profile: RouteProfile(route: Fixture.ridgeRoute),
            tint: .green,
            tracker: TrackerState()
        ) { _ in /* no-op */ }
        #expect(!holdsASelection(chart), "a selection held here re-runs the outer view on every drag event")
    }

    /// The body can be called here because the view has no state to install.
    @Test("the view around the plot does not read the tracker")
    func outerBodyDoesNotReadTheTracker() async {
        let tracker = TrackerState()
        let chart = ElevationChartView(
            profile: RouteProfile(route: Fixture.ridgeRoute),
            tint: .green,
            tracker: tracker
        ) { _ in /* no-op */ }
        let bodyCounter = ObservationCounter { _ = chart.body }
        let readCounter = ObservationCounter { _ = tracker.trackerDistance }

        tracker.trackerDistance = 500
        await settleDelegateHop(until: "the direct read hears the move") { readCounter.count == 1 }

        #expect(readCounter.count == 1, "precondition: a read of the tracker hears it move")
        #expect(bodyCounter.count == 0, "the outer body re-runs on every scrub step and every fix")
    }

    @Test("the selection the chart reads back is unobserved, and the one handed on is observed")
    func selectionIsObservedOnlyWhereItIsHandedOn() async {
        let scrub = ElevationScrubSelection()
        let readBack = ObservationCounter { _ = scrub.distance }
        let handedOn = ObservationCounter { _ = scrub.handedOn }

        scrub.select(120)
        await settleDelegateHop(until: "the relay hears the selection") { handedOn.count == 1 }
        #expect(scrub.distance == 120)
        #expect(scrub.handedOn == 120)

        scrub.select(nil)
        await settleDelegateHop(until: "the relay hears the release") { handedOn.count == 2 }
        #expect(scrub.distance == nil)
        #expect(scrub.handedOn == nil)

        #expect(handedOn.count == 2, "the relay hears a selection and a release")
        #expect(readBack.count == 0, "a read through the binding would tie Swift Charts' display to the selection")
    }
}
