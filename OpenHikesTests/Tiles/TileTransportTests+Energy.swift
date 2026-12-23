//
//  TileTransportTests+Energy.swift
//  OpenHikesTests
//
//  What the cache refuses to put on the radio, and what it still must not
//  refuse. Drawn through the real ``TileCache`` rather than through
//  ``TileNetworkPolicy`` alone, because the policy being right and the cache
//  actually consulting it are two different claims and only the second one
//  saves a hiker any battery.
//
//  An extension of `TileTransportTests` for the reason given in
//  `TileTransportTests+Deletion.swift`: `StubTileProtocol` is process-wide and
//  the parent suite is `.serialized` to keep it that way.
//

import Foundation
import MapKit
@testable import OpenHikes
import Testing

extension TileTransportTests {

    /// Low Data Mode is the one condition with no override. The user has told
    /// the system to stop speculative traffic system-wide, and a hiking app is
    /// not the exception to that.
    @Test("in Low Data Mode nothing leaves the device")
    func lowDataModeSuppressesEverything() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())
        stub.cache.setNetworkConditions(
            TileNetworkConditions(isOnline: true, isConstrained: true)
        )

        #expect(await stub.cache.loadTile(forKey: key, url: url()) == nil)
        #expect(StubTileProtocol.requestCount == 0)
    }

    /// Suppression is not a server failure. The overlay preserves that fact so
    /// the renderer does not escalate its retry backoff while Low Data Mode is
    /// doing exactly what the user asked it to do.
    @Test("Low Data Mode suppression is not reported as a failed load")
    func lowDataModeSuppressionIsNotAFailure() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        stub.cache.setNetworkConditions(
            TileNetworkConditions(isOnline: true, isConstrained: true)
        )
        let overlay = TileOverlay(
            providerID: "osm",
            urlTemplate: "https://tiles.example.invalid/{z}/{x}/{y}.png",
            cache: stub.cache,
            autoSaveStore: stub.store
        )
        let path = MKTileOverlayPath(x: 9500, y: 14_600, z: 15, contentScaleFactor: 2)

        let disposition = await offMainEnergy { await overlay.cacheTile(at: path) }

        #expect(disposition == .suppressed)
        #expect(StubTileProtocol.requestCount == 0)
    }

    /// Leaving Low Data Mode is just as much an interactive-fetch transition
    /// as reconnecting. Renderers must clear any older genuine failures and
    /// redraw immediately instead of waiting for their existing backoff.
    @Test("leaving Low Data Mode notifies renderers to retry")
    func leavingLowDataModeNotifiesObservers() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        stub.cache.setNetworkConditions(
            TileNetworkConditions(isOnline: true, isConstrained: true)
        )

        final class Listener: TileCacheObserver, @unchecked Sendable {
            var unblocked = false

            func tileCacheDidUnblockInteractiveFetches() { unblocked = true }
        }

        let listener = Listener()
        stub.cache.addObserver(listener)
        stub.cache.setNetworkConditions(TileNetworkConditions(isOnline: true))

        await settleDelegateHop(until: "Low Data Mode exit to reach the renderer") {
            listener.unblocked
        }
        #expect(listener.unblocked)
    }

    /// Low Power Mode is a battery signal and cellular a metered radio. Both
    /// stop work ahead of need (``TileNetworkPolicy``), and leave the map the
    /// hiker is reading alone.
    @Test("in Low Power Mode and on cellular the map still draws")
    func lowPowerModeAndCellularKeepTheMap() async {
        let stub = TileSandbox(scripted: true, power: PowerState(isLowPowerModeEnabled: true))
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())
        stub.cache.setNetworkConditions(TileNetworkConditions(isOnline: true, isExpensive: true))

        #expect(await stub.cache.loadTile(forKey: key, url: url()) != nil)
        #expect(StubTileProtocol.requestCount == 1)
    }
}

/// Runs the overlay's async path away from the main actor, where its cache and
/// auto-save file work is required to execute.
@concurrent
private func offMainEnergy<T: Sendable>(_ work: @Sendable () async -> T) async -> T {
    await work()
}
