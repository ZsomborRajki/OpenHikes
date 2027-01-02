//
//  HikeRouteInputTests.swift
//  OpenHikesDataTests
//
//  What a hike looks like off the main actor. The name is what is pinned: the
//  widget and the watch draw the one the hiker gave it, not the one it was
//  imported under. So is where it may be read from: a context of its own, off
//  the main actor.
//

import Foundation
@testable import OpenHikesData
import Testing

@Suite("Hike route input")
struct HikeRouteInputTests {
    @Test("a renamed hike is carried under the name the hiker gave it")
    func renamedHikeCarriesItsCustomName() {
        let hike = Hike(title: "Afternoon Walk", distanceMeters: 5200)
        hike.customName = "Jenner Ridge"
        #expect(HikeRouteInput(hike: hike).title == "Jenner Ridge")
    }

    @Test("a hike nobody renamed is carried under its own title")
    func unrenamedHikeCarriesItsTitle() {
        let hike = Hike(title: "Afternoon Walk", distanceMeters: 5200)
        #expect(HikeRouteInput(hike: hike).title == "Afternoon Walk")
    }

    @Test("the route and its figures are carried as the hike holds them")
    func carriesTheHikesValues() {
        let route = [
            RouteCoordinate(latitude: 47.55, longitude: 12.98),
            RouteCoordinate(latitude: 47.56, longitude: 12.99),
        ]
        let hike = Hike(title: "Loop", distanceMeters: 1350, tintHex: "#FF8800", route: route)
        let input = HikeRouteInput(hike: hike)
        #expect(input.hikeID == hike.id)
        #expect(input.tintHex == "#FF8800")
        #expect(input.totalDistanceMeters == 1350)
        #expect(input.route == route)
    }

    @Test("the input is read wherever the hike's context lives, not only on the main actor")
    func readsWithoutTheMainActor() {
        let hike = Hike(title: "Afternoon Walk", distanceMeters: 5200)
        hike.customName = "Jenner Ridge"
        #expect(Self.readWithoutIsolation(hike).title == "Jenner Ridge")
    }

    /// Compiles only while the initialiser and ``Hike/displayTitle`` are both
    /// nonisolated. The widget's background match builds one off the main
    /// actor, from a context it fetched the hike into there, and a main-actor
    /// initialiser called from that match is a Swift 6 error that
    /// `@preconcurrency` had quietly turned into a build warning.
    nonisolated private static func readWithoutIsolation(_ hike: Hike) -> HikeRouteInput {
        HikeRouteInput(hike: hike)
    }
}
