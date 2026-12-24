//
//  OpenHikesModel+Wikidata.swift
//  OpenHikes
//
//  Where the place cards ask Wikipedia, assembled at launch.
//

import Foundation

extension OpenHikesModel {
    /// The place cards' way to Wikidata, Wikipedia and Commons, or `nil` for a
    /// launch under test, which draws every card without its section:
    /// Wikimedia's services are run for everybody on donations. The one way
    /// past is the scenario that seeds the places: see
    /// ``SeededWikidataPlaceSource``.
    static func makeWikidataLookup() -> WikidataPlaceLookup? {
        #if DEBUG
        if SeededTrailPointSource.Scenario(argument: AppLaunchEnvironment.launch.trailPointScenarioName) == .seeded {
            return WikidataPlaceLookup(source: SeededWikidataPlaceSource())
        }
        #endif
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return WikidataPlaceLookup(source: WikidataPlaceSource())
    }
}
