//
//  TrailLegAnswerCache.swift
//  OpenHikes
//

import OrderedCollections

/// A router's settled answers by their two ends, bounded, because a router
/// lives as long as the app does and an answer can be hundreds of coordinates.
/// The oldest goes first: least recently used would need a write on every read.
nonisolated struct TrailLegAnswerCache<Answer: Sendable>: Sendable {
    /// How many answers are kept. A twenty-point trail has nineteen legs, and
    /// each edit adds at most two.
    let capacity = 256

    /// In the order each pair of ends was first answered.
    private var answers: OrderedDictionary<TrailLegEnds, Answer> = [:]

    subscript(ends: TrailLegEnds) -> Answer? { answers[ends] }

    /// Never a refusal: see the header of `TrailLegRouter.swift`.
    mutating func store(_ answer: Answer, for ends: TrailLegEnds) {
        answers.updateValue(answer, forKey: ends)
        guard answers.count > capacity else { return }
        answers.removeFirst(answers.count - capacity)
    }

    mutating func forget(_ ends: TrailLegEnds) {
        answers.removeValue(forKey: ends)
    }
}
