//
//  TrailLegMemo.swift
//  OpenHikes
//
//  The shapes this drawing has already been given, so that a stop deleted,
//  moved or dragged away and put back brings its legs back without asking.
//
//  Only the answers are kept, ``TrailLegSnap/snapped`` and
//  ``TrailLegSnap/unmapped(_:)``. A refusal is not, because *Retry* has to be
//  able to ask again.
//
//  Bounded, because a snapped leg can be hundreds of coordinates. The oldest
//  goes first, and losing one costs a question the router usually answers
//  from its own cache. Least recently used would need a write on every read.
//

import Foundation
import OrderedCollections

/// The settled leg shapes a drawing has been given, bounded.
nonisolated struct TrailLegMemo: Equatable, Sendable {
    /// How many settled legs are kept. A twenty-point trail has nineteen, and
    /// each edit adds at most two.
    static let capacity = 256

    /// In the order each pair of ends was first written, which an eviction
    /// takes from the front of.
    private var shapes: OrderedDictionary<TrailLegEnds, TrailLeg> = [:]

    /// Remembers `leg`, if it is an answer, and ignores it otherwise.
    mutating func remember(_ leg: TrailLeg) {
        guard Self.isWorthRemembering(leg.snap) else { return }
        shapes.updateValue(leg, forKey: leg.ends)
        shapes.evictOldest(beyond: Self.capacity)
    }

    mutating func remember(_ legs: [TrailLeg]) {
        for leg in legs { remember(leg) }
    }

    /// The shape this leg was last given, or `nil`. Its id becomes that of the
    /// waypoint it now arrives at, the one thing about a remembered leg that
    /// can have changed.
    func leg(_ ends: TrailLegEnds, arrivingAt id: UUID) -> TrailLeg? {
        guard var leg = shapes[ends] else { return nil }
        leg.id = id
        return leg
    }

    /// Whether a leg in this state is an answer. See the file header.
    private static func isWorthRemembering(_ snap: TrailLegSnap) -> Bool {
        switch snap {
        case .snapped, .unmapped: true
        case .freehand, .refused, .directionsUnavailable, .routing: false
        }
    }
}

/// A router's settled answers by their two ends, bounded as the memo is,
/// because a router lives as long as the app does.
///
/// Generic over what an answer is kept as: ``OverpassTrailLegRouter`` keeps the
/// route with the ground it was worked out over.
nonisolated struct TrailLegAnswerCache<Answer: Sendable>: Sendable {
    /// In the order each pair of ends was first answered.
    private var answers: OrderedDictionary<TrailLegEnds, Answer> = [:]

    subscript(ends: TrailLegEnds) -> Answer? { answers[ends] }

    /// Keeps `answer` for `ends`. Never a refusal, so that *Try Again* can ask
    /// again.
    mutating func store(_ answer: Answer, for ends: TrailLegEnds) {
        answers.updateValue(answer, forKey: ends)
        answers.evictOldest(beyond: TrailLegMemo.capacity)
    }

    /// Drops the answer for `ends`: one about ground that has changed since.
    mutating func forget(_ ends: TrailLegEnds) {
        answers.removeValue(forKey: ends)
    }
}

nonisolated private extension OrderedDictionary {
    /// Drops the entries written first until at most `capacity` are left.
    mutating func evictOldest(beyond capacity: Int) {
        guard count > capacity else { return }
        removeFirst(count - capacity)
    }
}
