//
//  TrailDraftElevation.swift
//  OpenHikes
//
//  The climb and descent of the trail being drawn, read from the elevation
//  squares (``ElevationSquareLibrary``).
//
//  Every edit and every leg that lands changes the line, so the heights are
//  asked for once the drawing has been still for ``quietPeriod``. The figures
//  go the moment the line moves, not when it settles: a climb beside another
//  line's length is worse than none. That also moves the revision on, so a
//  change still waiting when the drawing is saved or discarded asks nothing.
//
//  A line is read at ``CuratedElevationRequest/maximumShapePoints`` however
//  long it is: the chart can plot no more, and denser heights, unsmoothed,
//  overstate the climb.
//
//  Nothing waits for this. No signal, no server and ground with no heights
//  all show no figures, and Save takes whatever has landed.
//

import AsyncAlgorithms
import Foundation
import Observation
import OpenHikesData

/// The heights of the trail being drawn, and the one thing that asks for them.
/// Not part of the drawing: nothing here is written down.
@Observable
final class TrailDraftElevation {
    /// How long the drawing has to stand still. A hiker puts points down about
    /// once a second, so anything shorter asks once per point, and much longer
    /// comes after they have stopped looking. Argued, not measured.
    static let quietPeriod: Duration = .seconds(2)

    /// What the line climbs and drops, or `nil` for a line nothing has measured
    /// yet. Read by ``TrailDraftLineHeader`` alone, so an answer does not
    /// rebuild the list under it.
    private(set) var summary: RouteElevationSummary?

    /// Whether a question is out right now: the header's small spinner. The
    /// quiet period restarts with every edit, so it does not show while the
    /// hiker is drawing.
    private(set) var isMeasuring = false

    /// The heights themselves, and the points they were read at, for Save.
    /// ``RouteHeightSamples/interpolating(_:)`` puts them on the line, and
    /// refuses a different one.
    ///
    /// **Untracked**, because no body reads it: published, one answer would be
    /// two invalidations.
    @ObservationIgnored private(set) var samples: RouteHeightSamples?

    /// Whether this launch can ask at all: false for a preview and under tests,
    /// where nothing is scheduled either.
    var isAvailable: Bool { source != nil }

    @ObservationIgnored private let draft: TrailDraft
    @ObservationIgnored private let source: (any CuratedElevationSourcing)?
    /// Where each change to the line is sent, as its revision. Only the newest
    /// is kept, because the reader asks about the line as it stands.
    @ObservationIgnored private let changes: AsyncStream<Int>.Continuation
    /// The one task reading ``changes`` through the quiet period. `nil` for a
    /// launch that cannot ask, and readable so a suite can see that.
    @ObservationIgnored private(set) var reader: Task<Void, Never>?
    /// Which line the figures are about: one more for every change and every
    /// time they are forgotten.
    @ObservationIgnored private(set) var revision = 0
    /// The last revision the quiet period let through, asked about or not.
    ///
    /// **Test seam.** A settled change that asks nothing has no other effect a
    /// suite could wait on.
    @ObservationIgnored private(set) var settledRevision: Int?
    /// The question in flight, from the settle to the answer. Readable because
    /// a cancelled one finishes with no effect to wait on.
    @ObservationIgnored private(set) var measurement: Task<Void, Never>?
    @ObservationIgnored private var deliver: ((RouteHeightSamples) -> Void)?

    /// - Parameter draft: read when the drawing settles and not handed in per
    ///   change, because flattening a snapped line is thousands of coordinates.
    /// - Parameter source: `nil` for a launch that must not ask.
    /// - Parameter clock: what the quiet period is measured on, a suite's own
    ///   under test.
    init(
        draft: TrailDraft,
        source: (any CuratedElevationSourcing)? = nil,
        clock: some Clock<Duration> = ContinuousClock()
    ) {
        self.draft = draft
        self.source = source
        let (revisions, continuation) = AsyncStream.makeStream(of: Int.self, bufferingPolicy: .bufferingNewest(1))
        changes = continuation
        guard source != nil else { return }
        reader = Task { [weak self] in
            for await settled in revisions.debounce(for: Self.quietPeriod, clock: clock) {
                self?.settle(settled)
            }
        }
    }

    /// Non-isolated, so that releasing the last reference never requires the
    /// main actor. Finishing the stream ends the reader.
    nonisolated deinit { changes.finish() }

    /// Where the heights go once they land, besides ``samples``:
    /// ``TrailDraftShading``. Set once, by the controller.
    func onMeasured(_ deliver: @escaping (RouteHeightSamples) -> Void) {
        self.deliver = deliver
    }

    /// The line moved, by an edit or by a leg landing. Not for an edit to a
    /// place, which would ask again for the same number.
    func drawingDidChange() {
        guard isAvailable else { return }
        // Before the quiet period, so the figure goes the instant the line
        // does.
        clear()
        changes.yield(revision)
    }

    /// The drawing has stood still since change `settled`: one question, about
    /// the line as it now stands.
    private func settle(_ settled: Int) {
        settledRevision = settled
        // No longer the newest: the drawing was saved or discarded while this
        // waited, or the debounce, which reads the stream on a task of its own,
        // let it through before it had read the one that replaced it.
        guard settled == revision, let source else { return }
        // Not while a leg is waiting for its path, because the answer would be
        // thrown away when it lands. A leg that lands asks again. Overpass
        // often takes longer than the quiet period, so without this a long
        // route asked once per leg.
        guard !draft.isRouting else { return }
        let route = draft.routeCoordinates
        // One point has no climb.
        guard route.count > 1 else { return }
        isMeasuring = true
        measurement = Task { [weak self] in
            // Before the question too: this task can be cancelled before its
            // first line, and the source would still read the squares, and
            // could start a read of the server's list that outlives the
            // question.
            guard !Task.isCancelled else { return }
            let measured = await source.samples(of: route)
            // After the await too, because the drawing may have moved. It
            // guards the spinner as well, so no `defer`: a cancelled question
            // can return after its successor was asked, when the flag is no
            // longer its own.
            guard let self, !Task.isCancelled else { return }
            isMeasuring = false
            guard let measured else { return }
            samples = measured
            summary = measured.summary
            deliver?(measured)
        }
    }

    /// Drops the answer, cancels the question out about it, and moves the
    /// revision on, so that a change still waiting asks nothing about the next
    /// drawing.
    ///
    /// ``isMeasuring`` goes at once, because no number is coming for the line
    /// now on screen.
    func clear() {
        measurement?.cancel()
        measurement = nil
        revision &+= 1
        isMeasuring = false
        samples = nil
        summary = nil
    }
}
