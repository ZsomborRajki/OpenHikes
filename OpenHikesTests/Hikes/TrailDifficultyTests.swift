//
//  TrailDifficultyTests.swift
//  OpenHikesTests
//
//  How a way's `sac_scale` tag becomes a grade.
//

@testable import OpenHikes
import Testing

@Suite("Trail difficulty classification")
struct TrailDifficultyTests {
    /// Spelled out rather than read off the raw values: they are OSM's words
    /// and the keys a stored hike's breakdown is written under.
    @Test(
        "each SAC grade is read from OSM's own word for it",
        arguments: [
            ("hiking", TrailDifficulty.hiking),
            ("mountain_hiking", .mountainHiking),
            ("demanding_mountain_hiking", .demandingMountainHiking),
            ("alpine_hiking", .alpineHiking),
            ("demanding_alpine_hiking", .demandingAlpineHiking),
            ("difficult_alpine_hiking", .difficultAlpineHiking),
        ]
    )
    func classifiesGrades(tag: String, expected: TrailDifficulty) {
        #expect(TrailDifficulty(sacScale: tag) == expected)
        #expect(expected.rawValue == tag)
    }

    @Test("spaces around a tag and capital letters in it are read past")
    func normalizesTheTag() {
        #expect(TrailDifficulty(sacScale: "  Mountain_Hiking \n") == .mountainHiking)
        #expect(TrailDifficulty(sacScale: "HIKING") == .hiking)
    }

    /// A tag that spells one of the app's own two words for not knowing is on
    /// a mapped way, so it never reads as `unmapped`.
    @Test(
        "a tag that names no grade is unknown",
        arguments: [
            nil, "", "   ", "T2", "strolling", "mountain hiking", "hiking;mountain_hiking",
            "unknown", "unmapped", " Unmapped ",
        ] as [String?]
    )
    func anythingElseIsUnknown(tag: String?) {
        #expect(TrailDifficulty(sacScale: tag) == .unknown)
    }

    @Test("only the six grades claim to be surveyed")
    func surveyedCategories() {
        #expect(TrailDifficulty.allCases.filter { !$0.isSurveyed } == [.unknown, .unmapped])
        #expect(TrailDifficulty.allCases.count == 8)
    }
}
