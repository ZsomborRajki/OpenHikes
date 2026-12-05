//
//  HikeRecorderTests+GapEnds.swift
//  OpenHikesTests
//
//  A stretch with no fixes is bridged over the trail graph at Stop, and the
//  graph has to hold the ground at either end of it. The recorder asks for a
//  fix's region as the fix arrives, but the fixes either side of a dead zone
//  are the ones most likely to arrive with no signal, so their regions may
//  never have been fetched. Stop's download names them after the regions
//  between, which nothing else names.
//
//  Through a provider standing in for Overpass, never the network — see
//  *Deliberate test seams*.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

extension HikeRecorderTests {
    /// 4 km due north from 47.63° N, 12.86° E, an hour without a fix: the fix
    /// before it is in row 1430 of the z12 grid and the fix after it in row
    /// 1429, so the straight line between runs through no third region.
    @Test("Stop downloads the regions a lost stretch's fixes are in when they arrived with no signal")
    func stopDownloadsTheRegionsAGapsFixesAreIn() async throws {
        let provider = ReconnectingTrailGraphProvider()
        let recorder = makeRecorder(trailGraphProvider: provider)
        await recorder.start()
        let latitudes = [47.63, 47.666]
        let regions = try latitudes.map { latitude in
            try #require(provider.region(containing: CLLocationCoordinate2D(latitude: latitude, longitude: 12.86)))
        }
        try #require(regions.map(\.y) == [1430, 1429])

        source.deliver(fix(latitude: latitudes[0]))
        clock.advance(by: 3600)
        source.deliver(fix(latitude: latitudes[1]))
        await settleDelegateHop(until: "both fixes' regions to be refused for want of signal") {
            regions.allSatisfy { region in
                if case .waiting? = recorder.trailGraphPrefetchStates[region] { true } else { false }
            }
        }
        await provider.reconnect()
        try await recorder.stop()
        let fetched = await provider.fetchedRegions()

        #expect(fetched == regions)
    }
}
