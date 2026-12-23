//
//  WidgetFormatFinitenessTests.swift
//  OpenHikesSharedTests
//
//  Every surface writes its figures through these, so the dash is held here
//  for the app, the widget and the watch alike.
//

import AppIntents
import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Figures that are not numbers")
struct WidgetFormatFinitenessTests {
    /// An average over a zero duration is an infinity, and a route carrying a
    /// height that isn't a number has a total that is none.
    @Test("a figure that is not a number reads as a dash", arguments: [Double.nan, .infinity, -.infinity])
    func readsAsAbsent(value: Double) {
        for locale in ["en_US", "de_DE"].map(Locale.init(identifier:)) {
            #expect(WidgetFormat.length(meters: value, locale: locale) == "—")
            #expect(WidgetFormat.length(meters: value, locale: locale, width: .wide) == "—")
            #expect(WidgetFormat.elevation(meters: value, locale: locale) == "—")
            #expect(WidgetFormat.elevation(meters: value, locale: locale, width: .wide) == "—")
            #expect(WidgetFormat.speed(metersPerSecond: value, locale: locale) == "—")
        }
        #expect(WidgetFormat.timeLeft(seconds: value) == "—")
        #expect(WidgetFormat.timeLeft(seconds: value, width: .wide) == "—")
    }

    @Test("a hike's subtitle in Spotlight has the same dash for its distance")
    func entitySubtitle() throws {
        let hike = SharedHikeSummary(id: UUID(), name: "Thumsee Loop", date: .now, distanceMeters: .nan)
        let subtitle = try #require(HikeEntity(hike).displayRepresentation.subtitle)
        #expect(String(localized: subtitle).hasSuffix(" · —"))
    }
}
