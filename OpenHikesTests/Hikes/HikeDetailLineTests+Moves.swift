//
//  HikeDetailLineTests+Moves.swift
//  OpenHikesTests
//
//  The screen's half of who matches a fix: while its follow loop does, the
//  tracker leaves the map's moves to it. `WalkMoveTests` holds what the
//  tracker does with that.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeDetailLineTests {
    private func keepsItsMoves(_ hike: Hike) -> Bool {
        model.backgroundTracker.leavesToScreen(.mapLocation, hikeID: hike.id)
    }

    @Test("the screen keeps the map's moves while it follows, and gives them up with Follow off or once closed")
    func theScreenKeepsTheMovesItMatches() async throws {
        let hike = Fixture.hike(in: container.mainContext)
        try await RemoteChangeLog.save(container.mainContext, settling: hike)
        try #require(hike.autoFollowEnabled, "the premise: Follow is on")
        await select(hike)
        #expect(!keepsItsMoves(hike))

        let window = try host(hike, withHikesList: false)
        defer { window.dismiss() }
        await window.settle(until: "the screen's follow loop is running") { self.keepsItsMoves(hike) }
        hike.autoFollowEnabled = false
        #expect(!keepsItsMoves(hike))
        hike.autoFollowEnabled = true
        #expect(keepsItsMoves(hike))

        model.locationManager.stop()
        #expect(!keepsItsMoves(hike), "the locked phone leaves the walk to the background feeds")
        model.locationManager.resume()
        #expect(keepsItsMoves(hike))

        window.dismiss()
        await window.settle(until: "the closed screen's loop has ended") { !self.keepsItsMoves(hike) }
    }
}
