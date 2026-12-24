//
//  OpenHikesModel+TrailPhotos.swift
//  OpenHikes
//
//  The trail maker and community map's photo source, and the maker's copy
//  into a saved hike, assembled at launch.
//

import Foundation

extension OpenHikesModel {
    static func makeTrailPhotoCopy() -> TrailDraftPhotoCopy {
        #if DEBUG
        if AppLaunchEnvironment.launch.refusesTrailPhotoCopy {
            return TrailDraftPhotoCopy(save: { _ in throw CocoaError(.fileWriteUnknown) })
        }
        #endif
        return TrailDraftPhotoCopy()
    }

    /// Where *Search this area*, the maker's and the *Community* tab's, asks
    /// for photographs, or `nil` for a launch under test: Wikimedia's API is
    /// run for everybody on donations.
    ///
    /// The ways past are the scenario that seeds the places, which seeds the
    /// photographs with them, and `--ui-test-community=commons`: see
    /// ``SeededCommonsPhotoSource``.
    static func makeTrailPhotoSource() -> (any CommonsPhotoSourcing)? {
        #if DEBUG
        let launch = AppLaunchEnvironment.launch
        if SeededTrailPointSource.Scenario(argument: launch.trailPointScenarioName) == .seeded
            || SeededCommunityTransport.Scenario(argument: launch.communityScenarioName) == .commons {
            return SeededCommonsPhotoSource()
        }
        #endif
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return makeLiveCommonsSource()
    }

    /// Where a hike with no photographs asks for Commons' along its line, or
    /// `nil` for a launch that must not ask: see ``HikeCommonsPhotos``.
    ///
    /// Not ``makeTrailPhotoSource()``'s scenarios: those launches open hikes
    /// whose photo strips their suites count. A launch gets seeded photographs
    /// here only by naming `--ui-test-hike-commons`.
    static func makeHikeCommonsPhotoSource() -> (any CommonsPhotoSourcing)? {
        #if DEBUG
        if AppLaunchEnvironment.launch.seedsHikeCommonsPhotos {
            return SeededCommonsPhotoSource()
        }
        #endif
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        return makeLiveCommonsSource()
    }

    /// Wikimedia Commons, with what it said about each file kept in `Caches`:
    /// see ``CommonsPhotoStore``.
    static func makeLiveCommonsSource() -> WikimediaCommonsSource {
        WikimediaCommonsSource(store: CommonsPhotoStore.defaultDirectory().map { CommonsPhotoStore(directory: $0) })
    }
}
