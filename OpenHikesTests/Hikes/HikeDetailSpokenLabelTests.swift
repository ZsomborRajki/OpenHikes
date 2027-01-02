//
//  HikeDetailSpokenLabelTests.swift
//  OpenHikesTests
//
//  What VoiceOver reads the hike detail's figures by. The two averages are
//  captioned "… Avg Speed", which a voice would have to guess at, and are
//  spoken in full, as every surface speaks its average (*Settled decisions*
//  in the repository instructions). Every other figure is spoken by its
//  caption. A figure with a unit is spoken with the unit in words, because
//  VoiceOver reads "km" as letters.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Hike detail spoken labels")
struct HikeDetailSpokenLabelTests {
    private static let start = Date(timeIntervalSince1970: 1_757_000_000)
    private static let distanceMeters = 8000.0

    /// A fix an hour and two kilometres apart, climbing: a clock to divide
    /// by, so both averages are drawn.
    private static let route = [800.0, 1300, 1800, 1600].enumerated().map { index, elevation in
        RouteCoordinate(
            latitude: 47.60 + Double(index) * 0.02,
            longitude: 12.90,
            elevation: elevation,
            timestamp: start.addingTimeInterval(Double(index) * 3600)
        )
    }

    private func stats() async throws -> [Stat] {
        let figures = try await HikeDetailPreparation.prepare(
            route: Self.route,
            distanceMeters: Self.distanceMeters
        ).figures
        return figures.headline + figures.details
    }

    @Test("both averages are spoken in full under the captions that shorten them")
    func averagesAreSpokenInFull() async throws {
        let stats = try await stats()
        let overall = try #require(stats.first { $0.label == "Overall Avg Speed" })
        let moving = try #require(stats.first { $0.label == "Moving Avg Speed" })

        #expect(overall.spokenLabel == "Overall Average Speed")
        #expect(moving.spokenLabel == "Moving Average Speed")
    }

    @Test("a duration is spoken with its units in words")
    func aDurationIsSpokenInWords() async throws {
        let duration = try #require(try await stats().first { $0.label == "Duration" })

        #expect(duration.value == HikeFormat.duration(3 * 3600))
        #expect(duration.spokenValue == HikeFormat.spokenDuration(3 * 3600))
    }

    @Test("a length, a height and a speed are spoken with their units in words")
    func unitsAreSpokenInWords() async throws {
        let stats = try await stats()
        func stat(_ label: String) throws -> Stat {
            try #require(stats.first { $0.label == label }, "\(label)")
        }

        #expect(try stat("Distance").spokenValue == HikeFormat.spokenLength(Self.distanceMeters))
        #expect(try stat("Max Elevation").spokenValue == HikeFormat.spokenElevation(1800))
        #expect(try stat("Min Elevation").spokenValue == HikeFormat.spokenElevation(800))
        for label in ["Overall Avg Speed", "Moving Avg Speed"] {
            #expect(try stat(label).spokenValue?.hasSuffix("per hour") == true, "\(label)")
        }
    }

    @Test("a hike's progress is spoken with its distances in words, in the region's unit", arguments: [
        ("de_DE", "6,2 Kilometer covered", "3,8 Kilometer remaining"),
        ("en_US", "3.9 miles covered", "2.4 miles remaining"),
    ])
    func progressIsSpokenInWords(identifier: String, covered: String, remaining: String) {
        let locale = Locale(identifier: identifier)
        let walking = TrailProgressView.spokenValue(
            percent: 62,
            covered: 6200,
            timeLeft: nil,
            remaining: 3800,
            locale: locale
        )
        let following = TrailProgressView.spokenValue(
            percent: 62,
            covered: nil,
            timeLeft: nil,
            remaining: 3800,
            locale: locale
        )

        #expect(walking.contains(covered))
        #expect(walking.hasSuffix(remaining))
        #expect(following.hasSuffix(remaining))
    }

    /// Read off every figure the screen draws rather than the two above, so
    /// that a row added later under an "Avg" caption is held to it too.
    @Test("no figure is spoken as \"Avg\", and the rest are spoken by their captions")
    func noFigureIsSpokenAsAnAbbreviation() async throws {
        let stats = try await stats()
        #expect(stats.contains { $0.label.contains("Avg") }, "the route has a clock, so the averages are drawn")

        for stat in stats {
            let spoken = stat.spokenLabel ?? stat.label
            #expect(!spoken.contains("Avg"), "\(stat.label) is spoken \"\(spoken)\"")
            if !stat.label.contains("Avg") {
                #expect(stat.spokenLabel == nil, "\(stat.label) is spoken by its caption")
            }
        }
    }
}
