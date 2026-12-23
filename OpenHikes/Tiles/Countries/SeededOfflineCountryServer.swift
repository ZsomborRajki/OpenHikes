//
//  SeededOfflineCountryServer.swift
//  OpenHikes
//
//  A tile server for the UI suites that lists areas and serves none of them. A
//  launch gets one only by naming a scenario,
//  `--ui-test-offline-countries=<seeded|downloaded|showcase|refused>`, and the
//  whole file is `#if DEBUG`.
//
//  Only the fetch of the manifest is faked. The manifest is a fixture in the
//  server's own format, read by the app's decoder. Nothing downloads: the
//  launch has no session, and ``url(of:)`` names a host that cannot resolve.
//
//  `OfflineCountriesSeed.json` lists ten areas: seven countries with coarse
//  outlines, and three states of the United States, a country split by region.
//  Germany alone holds the `ThumseeLoopFast` fixture's trail. Each order puts a
//  different area first: Austria by name, Germany nearest the trailhead, France
//  by size.
//
//  `OfflineCountriesShowcase.json` is a copy of the server's manifest of build
//  20261120, for the App Store frame. The suites keep the ten, whose order they
//  can predict.
//

import Foundation

#if DEBUG

nonisolated struct SeededOfflineCountryServer: OfflineCountryServing {
    enum Scenario: String, CaseIterable {
        /// The ten areas in `OfflineCountriesSeed.json`.
        case seeded = "seeded"
        /// The ten again, one of them on the device: ``downloads(from:)``.
        case downloaded = "downloaded"
        /// Every area the real server lists, for the App Store frame.
        case showcase = "showcase"
        /// Every request for the list fails.
        case refused = "refused"

        /// `nil` for a launch that did not ask, which must get no server.
        init?(argument: String?) {
            guard let argument, let named = Self(rawValue: argument) else { return nil }
            self = named
        }

        static let downloadedArea = "SI"

        /// What a launch of this scenario holds as downloaded: for
        /// `downloaded`, Slovenia with its zoom 15, for a suite to delete. No
        /// file is behind it, so nothing opens or draws it.
        func downloads(from manifest: OfflineCountryManifest) -> [OfflineCountryStore.Record] {
            guard self == .downloaded else { return [] }
            return manifest.readableCountries.filter { $0.id == Self.downloadedArea }.map { area in
                OfflineCountryStore.Record(
                    country: area,
                    installedAt: Date(timeIntervalSinceReferenceDate: 0),
                    hasDetail: true
                )
            }
        }
    }

    enum Failure: Error, Equatable {
        case refused
        case missingFixture
    }

    static let fixtureName = "OfflineCountriesSeed"
    static let showcaseFixtureName = "OfflineCountriesShowcase"

    let scenario: Scenario

    @concurrent
    func manifest() async throws -> OfflineCountryManifest {
        try listed()
    }

    /// The scenario's list, which for the showcase is megabytes: off the main
    /// actor, through ``manifest()``.
    func listed() throws -> OfflineCountryManifest {
        let fixture: String
        switch scenario {
        case .seeded, .downloaded: fixture = Self.fixtureName
        case .showcase: fixture = Self.showcaseFixtureName
        case .refused: throw Failure.refused
        }
        guard let url = Bundle.main.url(forResource: fixture, withExtension: "json") else {
            throw Failure.missingFixture
        }
        return try OfflineCountryManifest.catalog(from: Data(contentsOf: url))
    }

    /// Somewhere that answers nothing: `.invalid` never resolves.
    func url(of file: OfflineCountryManifest.File) -> URL {
        Self.nowhere.appending(path: "countries/\(file.fileName)")
    }

    // swiftlint:disable:next force_unwrapping
    static let nowhere = URL(string: "https://offline-countries.invalid/")!
}

#endif
