//
//  StringCatalogTests.swift
//  OpenHikesTests
//
//  What the app's String Catalog holds in English, the development language.
//  `StringCatalogTests+Translations.swift` holds the translations to it.
//
//  Whether every string is *in* it cannot be asked here: an English key with no
//  entry of its own is not compiled into the bundle, and the lookup falls back
//  to the key. `Scripts/sync-string-catalogs.sh --check` asks the source tree.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("String catalog")
struct StringCatalogTests {
    nonisolated static let catalogFolders = [
        "OpenHikes", "OpenWidget", "OpenHikesWatch", "OpenHikesWatchWidgets"
    ]

    /// A little above the longest message the app needs, a reviewer's alert
    /// about a take-down that only half finished.
    nonisolated private static let longestCopy = 220

    @Test("the app is developed in English")
    func englishIsTheDevelopmentLanguage() {
        #expect(Bundle.main.developmentLocalization == "en")
    }

    @Test("a count reads in the singular for one and the plural for more")
    func countsArePluralVariations() {
        #expect(String(localized: "\(1) photos") == "1 photo")
        #expect(String(localized: "\(3) photos") == "3 photos")
    }

    /// The singulars no other suite reads back. A key edited without its catalog
    /// entry falls back to the plural wording.
    @Test("a sentence that spells out one keeps its singular wording")
    func singularVariationsReadAsWritten() {
        // `CommunityPhotoShareSheet.alreadySent` is private to its view, so
        // this one is read by its key.
        func alreadySent(_ count: Int) -> String {
            String(
                localized: """
                \(count) photos have already been sent from this hike, so they’re \
                left out. Tap one to send it again anyway.
                """
            )
        }
        #expect(alreadySent(1).hasPrefix("One photo has already been sent"))
        #expect(alreadySent(2).hasPrefix("2 photos have already been sent"))
        #expect(CommunityReviewPhotoWording.removalWarning(count: 1).hasPrefix("Publishing deletes the faded photo "))
        #expect(CommunityReviewPhotoWording.removalWarning(count: 2).hasPrefix("Publishing deletes the 2 faded photos"))
        #expect(CommunityReviewPhotoWording.incompleteDownload(missing: 1).hasPrefix("One of this submission’s photos"))
        #expect(CommunityReviewPhotoWording.incompleteDownload(missing: 2).hasPrefix("2 of this submission’s photos"))
        // `HikeMapCard` words its offline note privately too.
        #expect(
            String(localized: "Auto-saved \(1) tiles near the trail — storage limit reached.")
                == "Auto-saved 1 tile near the trail — storage limit reached."
        )
        // What VoiceOver reads the route's line width by, in `RouteStyleView`.
        #expect(String(localized: "\(1) points") == "1 point")
        #expect(String(localized: "\(2) points") == "2 points")
    }

    /// The singular drops the count but not the trail, so it names the trail
    /// by position (`%2$@`); a plain `%@` there would be handed the count.
    @Test("a singular that drops the count still names the trail")
    func singularKeepsLaterArguments() {
        let one = CommunityPhotoDisclosure.text(photoCount: 1, trailTitle: "Almbachklamm")
        #expect(one.hasPrefix("One photo goes on Almbachklamm, with the spot"))
        let two = CommunityPhotoDisclosure.text(photoCount: 2, trailTitle: "Almbachklamm")
        #expect(two.hasPrefix("2 photos go on Almbachklamm, each with the spot"))
    }

    @Test("figures beside a catalogued label stay locale-aware")
    func figuresStayLocaleAware() {
        let meters = Measurement(value: 1500, unit: UnitLength.meters)
        let style = Measurement<UnitLength>.FormatStyle(width: .abbreviated, usage: .road)
        let german = meters.formatted(style.locale(Locale(identifier: "de_DE")))
        let american = meters.formatted(style.locale(Locale(identifier: "en_US")))
        #expect(german != american)
    }

    /// `.swiftlint.yml` holds the literals that never reach a catalog.
    @Test("no English value uses a straight apostrophe", arguments: Self.catalogFolders)
    func catalogsUseTypographicApostrophes(folder: String) throws {
        let offenders = try Self.englishStrings(in: folder).filter { $0.contains("'") }
        #expect(offenders.isEmpty, "straight apostrophes in \(folder): \(offenders.sorted())")
    }

    /// `.swiftlint.yml` holds the literals. The words are read out of that file,
    /// so a word added there is checked here too.
    @Test("no English value uses a British spelling", arguments: Self.catalogFolders)
    func catalogsUseAmericanSpelling(folder: String) throws {
        let british = try Self.britishSpellings()
        // A control: a pattern misread out of the file would pass every catalog.
        #expect("Line Colour".contains(british))
        let offenders = try Self.englishStrings(in: folder).filter { $0.contains(british) }
        #expect(offenders.isEmpty, "British spellings in \(folder): \(offenders.sorted())")
    }

    /// A distance is a placeholder, or a hiker who reads miles everywhere else
    /// is told one in meters.
    @Test("no English value has a second word for a thing, or a distance written out", arguments: Self.catalogFolders)
    func catalogsKeepOneWording(folder: String) throws {
        let stray = #/\bphotographs?\b|\bcould not\b|\bany more[.,]|\bmeters?\b|\d\s?(?:k?m|mi|ft|yd)\b/#.ignoresCase()
        let offenders = try Self.englishStrings(in: folder).filter { $0.contains(stray) }
        #expect(offenders.isEmpty, "wordings in \(folder) the app has another for: \(offenders.sorted())")
    }

    @Test("no English value runs past a sentence or two", arguments: Self.catalogFolders)
    func catalogsKeepCopyShort(folder: String) throws {
        let long = try Self.englishStrings(in: folder).filter { $0.count > Self.longestCopy }
        #expect(long.isEmpty, "copy over \(Self.longestCopy) characters in \(folder): \(long.sorted())")
    }

    /// The words are the watch target's, in
    /// `WatchRecordingFigures+Caption.swift`, and the watch has no test bundle.
    ///
    /// A key no build extracts fails `sync-string-catalogs.sh --check` only
    /// until the next sync deletes it or marks it stale, so this reads the
    /// catalog that sync leaves behind. "Pace" is time per distance, and the
    /// figure is a speed.
    @Test("the watch captions its average as a speed, as the phone does")
    func watchCaptionsTheAverageAsASpeed() throws {
        let strings = try Self.catalog(in: "OpenHikesWatch")
        let speed = try #require(strings["Avg Speed"] as? [String: Any])
        #expect(speed["extractionState"] as? String != "stale")
        #expect(strings["Pace"] == nil)
    }

    /// What VoiceOver reads, where the tile shortens it to "Avg Speed".
    @Test("the watch speaks its average in full, as the phone does")
    func watchSpeaksTheAverageInFull() throws {
        let strings = try Self.catalog(in: "OpenHikesWatch")
        let spoken = try #require(strings["Average Speed"] as? [String: Any])
        #expect(spoken["extractionState"] as? String != "stale")
    }

    /// One for each way a word reaches its view as a `String`, which draws a
    /// bare literal verbatim and lists it nowhere. Read from the catalog for the
    /// reason the watch's caption above is.
    @Test("the settings, sync and offline-map words are in the app's catalog", arguments: [
        "Support OpenHikes",
        """
        OpenHikes is free, with every map and hiking feature included. OpenHikes Pro is an optional \
        subscription that supports its development and unlocks extra app icons.
        """,
        "Map Cache",
        "Maps Saved with Hikes",
        "Lock Screen & Widget",
        "Subscribed",
        "OpenHikes doesn’t have Always location access, so this can’t run.",
        "Sync Off",
        "Last synced %@.",
        "Apple Satellite",
        "OpenHikes couldn’t read the other hikes’ offline coverage. No tiles were deleted.",
    ])
    func settingsWordsReachTheCatalog(key: String) throws {
        let strings = try Self.catalog(in: "OpenHikes")
        let entry = try #require(strings[key] as? [String: Any], "\(key) is not in the app's catalog")
        #expect(entry["extractionState"] as? String != "stale")
    }

    /// The same for the hiking screens.
    @Test("the hike detail, totals and walk words are in the app's catalog", arguments: [
        "Elevation Gain",
        "Moving Average Speed",
        "Current Speed",
        "Statistics",
        "Keywords",
        "All Time",
        "Steepest",
        "Stopped",
        "Left open",
        "about %@ to go",
        "This trail has changed since the hike, so the stretches it covered can no longer be drawn along it.",
    ])
    func hikeDetailWordsReachTheCatalog(key: String) throws {
        let strings = try Self.catalog(in: "OpenHikes")
        let entry = try #require(strings[key] as? [String: Any], "\(key) is not in the app's catalog")
        #expect(entry["extractionState"] as? String != "stale")
    }

    /// The checkout this file was compiled from.
    static var sourceRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The word list the two spelling rules share: the one single-quoted pattern
    /// on the `british_spellings` anchor's line in `.swiftlint.yml`.
    private static func britishSpellings() throws -> Regex<AnyRegexOutput> {
        let configuration = try String(contentsOf: sourceRoot.appending(path: ".swiftlint.yml"), encoding: .utf8)
        let line = try #require(configuration.split(separator: "\n").first { $0.contains("&british_spellings") })
        let quoted = line.split(separator: "'", omittingEmptySubsequences: false)
        try #require(quoted.count == 3, "expected one single-quoted pattern on: \(line)")
        return try Regex(String(quoted[1]))
    }

    /// Every key with its entry, as the source tree has them.
    static func catalog(in folder: String, table: String = "Localizable") throws -> [String: Any] {
        let data = try Data(contentsOf: sourceRoot.appending(path: "\(folder)/\(table).xcstrings"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(json["strings"] as? [String: Any])
    }

    /// Every key, and every English value under it, plural and device variations
    /// included.
    private static func englishStrings(in folder: String) throws -> [String] {
        let strings = try catalog(in: folder)

        func values(in node: Any) -> [String] {
            guard let dictionary = node as? [String: Any] else { return [] }
            var all = (dictionary["stringUnit"] as? [String: Any])?["value"].map { [$0 as? String ?? ""] } ?? []
            for (key, child) in dictionary where key != "stringUnit" { all += values(in: child) }
            return all
        }

        return strings.flatMap { key, entry -> [String] in
            let english = (entry as? [String: Any])?["localizations"] as? [String: Any]
            return [key] + values(in: english?["en"] as Any)
        }
    }
}
