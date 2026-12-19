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
import OpenHikesData
import Synchronization

nonisolated final class StubTrailStrokeTracer: TrailStrokeTracing {
    struct Asked: Equatable, Sendable {
        let stroke: TrailStroke
        let ends: TrailTraceEnds
        let followingPaths: Bool
    }

    private struct State {
        var asked: [Asked] = []
        var isHolding: Bool
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let state: Mutex<State>

    init(holding: Bool = false) {
        state = Mutex(State(isHolding: holding))
    }

    /// The stroke joined to the route's ends as the plan joins it: the way
    /// under the finger where it was to follow paths, and otherwise the
    /// stops it is kept as.
    @concurrent
    func route(
        for stroke: TrailStroke,
        between ends: TrailTraceEnds,
        followingPaths: Bool
    ) async -> TrailTraceRoute {
        await withCheckedContinuation { continuation in
            // Counted and held under one lock, so a release cannot fall
            // between the two and leave this stroke waiting for good.
            let goesThrough = state.withLock { state in
                state.asked.append(Asked(stroke: stroke, ends: ends, followingPaths: followingPaths))
                guard state.isHolding else { return true }
                state.waiting.append(continuation)
                return false
            }
            if goesThrough { continuation.resume() }
        }
        let pieces = followingPaths
            ? [TrailTracePiece(coordinates: stroke.coordinates, isMatched: true)]
            : TrailStrokeMatcher.loose(stroke)
        return TrailTracePlan.route(for: pieces, between: ends)
    }

    var asked: [Asked] { state.withLock(\.asked) }
    var askedCount: Int { asked.count }

    /// Lets everything waiting through, and stops holding the next stroke.
    func release() {
        let held = state.withLock { state in
            state.isHolding = false
            defer { state.waiting = [] }
            return state.waiting
        }
        for continuation in held { continuation.resume() }
    }

    /// Lets the oldest waiting stroke through and keeps holding the rest.
    func releaseOne() {
        let next = state.withLock { state in
            state.waiting.isEmpty ? nil : state.waiting.removeFirst()
        }
        next?.resume()
    }
}
