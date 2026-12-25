//
//  StubTrailStrokeTracer.swift
//  OpenHikesTests
//
//  A tracer that answers what it is told to, says what it was asked, and
//  can be held open.
//
//  The seam ``TrailStrokeTracing`` exists to give — see *Deliberate test
//  seams*. What is worth asserting about ``TrailDraftTracing`` is the order
//  strokes are read in and what each is asked with, and a stroke whose route
//  has not landed is the state half of its rules are about: neither is
//  reachable against a tracer that reads a graph.
//
//  A lock rather than an actor, so that a suite's settle can read what was
//  asked from its condition, which cannot wait.
//

import Foundation
@testable import OpenHikes
import Synchronization

nonisolated final class StubTrailStrokeTracer: TrailStrokeTracing {
    struct Asked: Equatable, Sendable {
        let stroke: TrailStroke
        let followingPaths: Bool
    }

    let gate: TestGate
    private let strokes = Mutex<[Asked]>([])

    init(holding: Bool = false) {
        gate = TestGate(isOpen: !holding)
    }

    /// The way under the finger where the stroke was to follow paths, and
    /// otherwise the stops it is kept as.
    @concurrent
    func trace(_ stroke: TrailStroke, followingPaths: Bool) async -> TrailTrace {
        strokes.withLock { $0.append(Asked(stroke: stroke, followingPaths: followingPaths)) }
        await gate.wait()
        return followingPaths ? .asDrawn(stroke) : .loose(stroke)
    }

    var asked: [Asked] { strokes.withLock(\.self) }
    var askedCount: Int { asked.count }

    /// Lets everything waiting through, and stops holding the next stroke.
    func release() { gate.open() }
}
