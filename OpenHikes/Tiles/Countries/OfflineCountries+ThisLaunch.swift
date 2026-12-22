//
//  OfflineCountries+ThisLaunch.swift
//  OpenHikes
//
//  The countries' model the app itself runs with, and the one a suite's
//  launch gets in its place. Out of `OfflineCountries.swift`, which is at the
//  length the linter allows.
//

import Foundation

extension OfflineCountries {
    /// The app's: the OpenHikes tile server, the background session, the
    /// archives `TileCache.shared` draws from and the standard defaults. A
    /// suite's launch has none of them, and lists nothing, unless a UI
    /// scenario names a stand-in list (``SeededOfflineCountryServer``); even
    /// then it has no session, so nothing downloads.
    static func forThisLaunch() -> OfflineCountries {
        guard !AppLaunchEnvironment.isRunningTests else { return forSuiteLaunch() }
        return OfflineCountries(
            store: .applicationSupport(),
            server: OfflineCountryServer.openHikes,
            downloader: BackgroundCountryDownloader.shared,
            archives: .shared,
            defaults: .standard,
            networkDecision: { TileCache.shared.networkDecision(for: .speculative) },
            archivesDidChange: { TileCache.shared.notifyInteractiveFetchUnblocked() }
        )
    }

    /// A suite's: the stand-in list a UI scenario asked for, with what that
    /// scenario holds as downloaded, which is nothing for every one but
    /// `downloaded`; and no server for a launch that named none.
    private static func forSuiteLaunch() -> OfflineCountries {
        #if DEBUG
        let server = SeededOfflineCountryServer.Scenario(argument: AppLaunchEnvironment.offlineCountriesScenarioName)
            .map { SeededOfflineCountryServer(scenario: $0) }
        #else
        let server: (any OfflineCountryServing)? = nil
        #endif
        let countries = OfflineCountries(
            store: OfflineCountryStore(directory: FileManager.default.temporaryDirectory),
            server: server,
            downloader: nil,
            archives: nil
        )
        #if DEBUG
        if let server, server.scenario == .downloaded, let listed = try? server.listed() {
            countries.seed(installed: server.scenario.downloads(from: listed))
        }
        #endif
        return countries
    }
}
