//
//  HikeNameMatchTests.swift
//  OpenHikesTests
//
//  The order of the names that answer a search equally well: the alphabet of
//  the reader's language, where the match itself stays blind to accents. The
//  package's `HikeNameOrderTests` holds that alphabet for more languages.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Hike name match")
struct HikeNameMatchTests {
    private static func ranked(_ names: [String], matching query: String, in language: String) -> [String] {
        HikeNameMatch.rankedIndices(of: names, matching: query, locale: Locale(identifier: language))
            .map { names[$0] }
    }

    @Test("names that answer equally well go by the reader's alphabet", arguments: [
        // The first three start with the query, whatever stands on their S.
        ("pl_PL", "s", ["Sokolica", "Stożek", "Śnieżka", "Lisia Góra", "Łysica", "Wisła"]),
        ("pl_PL", "a", ["Cergowa", "Lubań", "Łysica", "Zakopane"]),
        ("sv_SE", "r", ["Orsa", "Zinkgruvan", "Åre", "Örebro"]),
    ])
    func equalAnswersFollowTheLanguage(language: String, query: String, names: [String]) {
        #expect(Self.ranked(names, matching: query, in: language) == names)
        #expect(Self.ranked(names.reversed(), matching: query, in: language) == names)
    }

    @Test("names with one place in the alphabet keep the order they came in")
    func tiesKeepTheirOrder() {
        #expect(
            Self.ranked(["Track 10", "Track 2", "track 02", "TRACK 2"], matching: "track", in: "en_US")
                == ["Track 2", "track 02", "TRACK 2", "Track 10"]
        )
    }
}
