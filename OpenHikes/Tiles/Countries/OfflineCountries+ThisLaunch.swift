//
//  OfflineCountries+ThisLaunch.swift
//  OpenHikes
//
//  The countries' model the app itself runs with, and the one a suite's launch
//  gets in its place.
//

import Foundation

extension OfflineCountries {
    /// The app's own. A suite's launch has no server, no session and no
    /// archives, and lists nothing unless a UI scenario names a stand-in list
    /// (``SeededOfflineCountryServer``); even then nothing downloads.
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

    /// A suite's: the list a UI scenario asked for, with what that scenario
    /// holds as downloaded, and no server for a launch that named none.
    private static func forSuiteLaunch() -> OfflineCountries {
        #if DEBUG
        let server = SeededOfflineCountryServer.Scenario(
            argument: AppLaunchEnvironment.launch.offlineCountriesScenarioName
        )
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
