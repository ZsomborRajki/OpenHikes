//
//  HikeSearch.swift
//  OpenHikes
//
//  Ranks the hiker's own hikes against the search query, and keeps the ranking.
//

import Foundation
import OpenHikesData

/// The hikes whose name matches the query, ranked by ``HikeNameMatch``.
///
/// The name matched is ``Hike/displayTitle``. A renamed hike keeps the import's
/// name in `title`, so ranking on that would make it unfindable by the only
/// name the hiker has seen for it.
///
/// The ranking is kept across body passes, because `MapSheetHikes.body` runs
/// far more often than the query changes: on every detent of a drag, for one.
/// It is kept by the trimmed query and by each hike's identity and display
/// title in order. A rename changes the ranking and not the list, and two hikes
/// can share a name, so without the identity the sheet could be handed rows for
/// deleted models.
final class HikeSearch {
    /// The trimmed query ``results`` answers. Empty means nothing is kept.
    private var query = ""
    /// The `hikes` that produced ``results``, reduced to what the ranking
    /// reads.
    private var inputs: [(id: UUID, displayTitle: String)] = []
    private var results: [Hike] = []

    /// Full rankings performed, for the tests: a kept answer and a new one look
    /// the same from outside.
    private(set) var rankingPasses = 0

    func rankedHikes(matching searchText: String, in hikes: [Hike]) -> [Hike] {
        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing is kept for an empty field, or a deleted hike's model would
        // live as long as the sheet is on screen.
        guard !trimmedQuery.isEmpty else {
            reset()
            return []
        }

        if trimmedQuery == query, isCacheValid(for: hikes) { return results }

        rankingPasses += 1
        query = trimmedQuery
        inputs = hikes.map { (id: $0.id, displayTitle: $0.displayTitle) }
        results = Self.rank(inputs, matching: trimmedQuery)
            .map { hikes[$0] }
        return results
    }

    /// Drops the ranking and every hike it holds.
    func clear() { reset() }

    private func reset() {
        query = ""
        inputs = []
        results = []
    }

    /// Runs on every body pass, so it compares two values a hike and allocates
    /// nothing.
    private func isCacheValid(for hikes: [Hike]) -> Bool {
        guard inputs.count == hikes.count else { return false }
        for (cached, hike) in zip(inputs, hikes)
        where cached.id != hike.id || cached.displayTitle != hike.displayTitle {
            return false
        }
        return true
    }

    /// Indices into the caller's array.
    private static func rank(_ inputs: [(id: UUID, displayTitle: String)], matching query: String) -> [Int] {
        HikeNameMatch.rankedIndices(of: inputs.map(\.displayTitle), matching: query)
    }
}
