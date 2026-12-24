//
//  TrailLegAnswerCache.swift
//  OpenHikes
//

import OrderedCollections

/// A router's settled answers by their two ends, bounded, because a router
/// lives as long as the app does and an answer can be hundreds of coordinates.
///
/// The oldest goes first. Least recently used would need a write on every read.
///
/// Generic over what an answer is kept as: ``OverpassTrailLegRouter`` keeps the
/// route with the ground it was worked out over.
nonisolated struct TrailLegAnswerCache<Answer: Sendable>: Sendable {
    /// How many answers are kept. A twenty-point trail has nineteen legs, and
    /// each edit adds at most two.
    let capacity = 256

    /// In the order each pair of ends was first answered.
    private var answers: OrderedDictionary<TrailLegEnds, Answer> = [:]

    subscript(ends: TrailLegEnds) -> Answer? { answers[ends] }

    /// Keeps `answer` for `ends`. Never a refusal, so that *Try Again* can ask
    /// again.
    mutating func store(_ answer: Answer, for ends: TrailLegEnds) {
        answers.updateValue(answer, forKey: ends)
        guard answers.count > capacity else { return }
        answers.removeFirst(answers.count - capacity)
    }

    /// Drops the answer for `ends`: one about ground that has changed since.
    mutating func forget(_ ends: TrailLegEnds) {
        answers.removeValue(forKey: ends)
    }
}
