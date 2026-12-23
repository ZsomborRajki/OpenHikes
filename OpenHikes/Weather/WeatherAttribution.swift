//
//  WeatherAttribution.swift
//  OpenHikes
//
//  Apple Weather's credits, which WeatherKit's terms ask for: its mark, and a
//  link to the legal page, on the screen that shows its data.
//
//  They are read from `WeatherService.attribution` and not kept in the app,
//  because Apple can change them.
//

import Foundation
import OpenHikesShared
import os
import WeatherKit

/// The parts of WeatherKit's `WeatherAttribution` the app draws, as a value a
/// suite can make.
nonisolated struct WeatherAttributionMarks: Equatable, Sendable {
    /// What the legal link is called until Apple's own wording has come.
    static let defaultLinkTitle = String(localized: "Other data sources")

    let legalPageURL: URL
    /// The combined mark, because the square one is the glyph without the
    /// words "Apple Weather". The one for dark backgrounds, because the
    /// weather sheet is always dark: a screen that can be light needs
    /// `combinedMarkLightURL` too.
    let markURL: URL
    let linkTitle: String

    init(
        legalPageURL: URL,
        markURL: URL,
        linkTitle: String = Self.defaultLinkTitle
    ) {
        self.legalPageURL = legalPageURL
        self.markURL = markURL
        // WeatherKit can send an empty string, which would be a link with
        // nothing to tap.
        self.linkTitle = linkTitle.isEmpty ? Self.defaultLinkTitle : linkTitle
    }

    init(_ attribution: WeatherAttribution) {
        self.init(
            legalPageURL: attribution.legalPageURL,
            markURL: attribution.combinedMarkDarkURL,
            linkTitle: attribution.legalAttributionText
        )
    }
}

nonisolated enum AppleWeatherAttribution {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "WeatherAttribution"
    )

    /// The wording drawn whether or not the marks arrive.
    static let serviceName = String(localized: "Apple Weather")

    static let markHeight: CGFloat = 18

    /// The trademark in text, for where the published mark is not drawn
    /// (``SharedWeatherReading/attributionMark``).
    static let textMark = SharedWeatherReading.attributionMark

    // A constant, so a typo should fail a test and not take away a link the
    // entitlement depends on.
    // swiftlint:disable:next force_unwrapping
    static let fallbackLegalPageURL = URL(string: "https://weatherkit.apple.com/legal-attribution.html")!

    /// The credits as WeatherKit reports them, or `nil` when it could not be
    /// asked. A hiker with no signal gets `nil`, so the caller has to draw the
    /// wording and the fallback link then: the terms still hold.
    static func marks(from service: WeatherService = .shared) async -> WeatherAttributionMarks? {
        do {
            return WeatherAttributionMarks(try await service.attribution)
        } catch {
            logger.error(
                "Weather attribution unavailable: \(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }
}
