//
//  StubTrailLegRouter.swift
//  OpenHikesTests
//
//  A leg router that answers whatever it is told to, and counts.
//
//  The seam ``TrailLegRouting`` exists to give: no suite may reach a
//  volunteer-run public API, and the policy worth asserting in
//  ``TrailDraftController`` is *who is asked and how often* — which is
//  invisible against a real router and is this type's whole reason for
//  existing.
//
//  It can also be held open. A question that has been asked and has not
//  answered is the state half the controller's rules are about — a leg
//  already in flight, a maker closed mid-question — and there is no way to be
//  in it against a router that answers immediately.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

actor StubTrailLegRouter: TrailLegRouting {
    /// What the next answer says, or `nil` for the answer a cancelled
    /// question gives — which is no answer at all.
    private var snap: TrailLegSnap?
    private var asked: [TrailLegEnds] = []
    /// The questions out now, and the most there have been at once.
    private var out = 0
    private(set) var mostOutAtOnce = 0
    /// The legs an area has come down over since they were asked about.
    private var downloaded: Set<TrailLegEnds> = []
    private let gate: TestGate

    init(answering snap: TrailLegSnap?, holding: Bool = false) {
        self.snap = snap
        gate = TestGate(isOpen: !holding)
    }

    func route(_ ends: TrailLegEnds) async -> TrailLegRoute? {
        asked.append(ends)
        out += 1
        mostOutAtOnce = max(mostOutAtOnce, out)
        defer { out -= 1 }
        downloaded.remove(ends)
        await gate.wait()
        guard let snap else { return nil }
        return .straight(along: ends, snap)
    }

    /// What every answer from here on says, or `nil` to answer the way a
    /// cancelled question does.
    func answer(with snap: TrailLegSnap?) {
        self.snap = snap
    }

    /// An area comes down over every leg asked about so far.
    func download() {
        downloaded = Set(asked)
    }

    func outdated(among legs: [TrailLegEnds]) -> [TrailLegEnds] {
        legs.filter(downloaded.contains)
    }

    /// Lets everything waiting through, and stops holding the next question.
    func release() { gate.open() }

    /// Lets the question that has waited longest through, and holds the rest.
    func releaseOne() { gate.releaseOne() }

    func askedCount() -> Int { asked.count }

    /// Returns once a question is out and held.
    @MainActor
    func waitUntilAsked(sourceLocation: SourceLocation = #_sourceLocation) async {
        await settleDelegateHop(until: "the router to be asked", sourceLocation: sourceLocation) {
            self.gate.isHolding
        }
    }

    /// Which legs were asked about, in order.
    ///
    /// The count answers *how often*; this answers *which*, which is the only
    /// way to assert that an edit re-resolved the adjacencies it changed and
    /// left the rest alone — the claim a reorder, a delete and a drag all
    /// rest on.
    func askedEnds() -> [TrailLegEnds] { asked }
}
