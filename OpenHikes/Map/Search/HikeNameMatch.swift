//
//  HikeNameMatch.swift
//  OpenHikes
//
//  Whether a name matches what was asked for, and how well. ``HikeSearch``
//  ranks the hiker's hikes by it, and ``OfflineCountryDirectory`` its areas.
//
//  Case, diacritics and width are folded away, because a hiker chooses none of
//  them: "Zurichberg" is what a keyboard without an umlaut types for
//  "Zürichberg". A name that only contains the query still answers it, ranked
//  below one that starts with it, or "Ridge" would lose "North Ridge Trail".
//
//  Siri and the pickers do not use this. ``HikeEntityQuery`` matches with
//  `SharedHikeCatalog.hikes(matching:)`, in a package that cannot see this
//  type, and that match is weaker on purpose: width is not folded, a blank
//  query is every hike, and the order is the catalogue's.
//

import Foundation

nonisolated enum HikeNameMatch {
    static let foldingOptions: String.CompareOptions = [
        .caseInsensitive, .diacriticInsensitive, .widthInsensitive
    ]

    /// `name` reduced to the form two names are compared in.
    static func key(_ name: String, locale: Locale = .current) -> String {
        name.folding(options: foldingOptions, locale: locale)
    }

    /// How well a folded name answers a folded query, lower being better, or
    /// `nil` for one that does not answer it. One number is both the filter and
    /// the sort key, so the two cannot read different rules.
    static func rank(nameKey: String, queryKey: String) -> Int? {
        guard nameKey.contains(queryKey) else { return nil }
        return nameKey.hasPrefix(queryKey) ? 0 : 1
    }

    /// The indices of `names` that answer `query`, best first, and
    /// alphabetically among equals.
    static func rankedIndices(of names: [String], matching query: String) -> [Int] {
        let locale = Locale.current
        let queryKey = key(query, locale: locale)
        return names.indices
            .compactMap { index -> (index: Int, rank: Int, nameKey: String)? in
                let nameKey = key(names[index], locale: locale)
                guard let rank = rank(nameKey: nameKey, queryKey: queryKey) else { return nil }
                return (index, rank, nameKey)
            }
            .sorted { lhs, rhs in
                if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                return lhs.nameKey < rhs.nameKey
            }
            .map(\.index)
    }
}
