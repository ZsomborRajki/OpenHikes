//
//  HikeOfflineCountryTileTests.swift
//  OpenHikesTests
//
//  What makes a hike's *Offline* tile measure which areas its line crosses.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Hike screen: the Offline tile's measure")
struct HikeOfflineCountryTileTests {
    /// The list kept on the device is there before the line is, so nothing but
    /// the line's landing can start the measure again.
    @Test("a tile drawn before its line has been read measures again once it lands, and not again for the same line")
    func measuresTheLineThatLands() async throws {
        let container = try Scratch.container()
        let hike = Fixture.hike(in: container.mainContext, title: "Ridge", route: Fixture.ridgeRoute)
        try await RemoteChangeLog.save(container.mainContext, settling: hike)
        let lines = SelectedLine()
        let watch = SelectedLineStoreWatch { lines.refresh() }
        let shown = ShownLine()
        let unread = HikeOfflineCountryTile.TaskKey(shown, catalog: 1)

        shown.show(hike, selection: lines, followedBy: watch)
        await shown.landing?.value

        let landed = HikeOfflineCountryTile.TaskKey(shown, catalog: 1)
        #expect(shown.current?.route == Fixture.ridgeRoute, "precondition: the line has landed")
        #expect(landed != unread)
        #expect(landed == HikeOfflineCountryTile.TaskKey(shown, catalog: 1))
        #expect(landed != HikeOfflineCountryTile.TaskKey(shown, catalog: 2), "a new list is measured against too")
    }
}
