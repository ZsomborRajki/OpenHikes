//
//  TrailDraftStopDescriptionTests.swift
//  OpenHikesTests
//
//  What the maker learns about its stops from the app's own map data, as the
//  drawing itself comes to hold it: a height that survives a stop being moved
//  away and back, and a path's name that arrives with the leg that brought
//  its graph.
//
//  ``TrailStopNamerChainTests`` holds the namer on its own. These go through
//  ``TrailDraftController``, which is where a review found both of them
//  missing: by replacing a stop with another search result and back, and by
//  watching a leg land.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Trail draft stop descriptions")
struct TrailDraftStopDescriptionTests {
    private enum Lake {
        static let longitude: Double = 12.97
        static let hut: Double = 47.5800
        static let chapel: Double = 47.5450
        static let hutHeight: Double = 1420
        static let chapelHeight: Double = 604
    }

    private static func coordinate(_ latitude: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: Lake.longitude)
    }

    /// The review's steps: pick a search result for a stop, replace it with
    /// another, then pick the first again.
    @Test("a stop replaced by another place and put back gets its height back")
    func aStopPutBackKeepsItsHeight() async throws {
        let ground = StubTrailStopGround()
        ground.setHeight(Lake.hutHeight, atLatitude: Lake.hut)
        ground.setHeight(Lake.chapelHeight, atLatitude: Lake.chapel)
        let maker = TrailDraftController(ground: ground)
        maker.setEditing(true)
        maker.appendWaypoint(at: Self.coordinate(Lake.hut), named: "Kührointhütte")
        await settleDelegateHop(until: "the hut's height") {
            maker.draft.waypoints.first?.heightMeters == Lake.hutHeight
        }
        let id = try #require(maker.draft.waypoints.first?.id)

        maker.placeWaypoint(id, at: Self.coordinate(Lake.chapel), named: "St. Bartholomä")
        await settleDelegateHop(until: "the chapel's height") {
            maker.draft.waypoints.first?.heightMeters == Lake.chapelHeight
        }
        maker.placeWaypoint(id, at: Self.coordinate(Lake.hut), named: "Kührointhütte")

        await settleDelegateHop(until: "the hut's height to be back") {
            maker.draft.waypoints.first?.heightMeters == Lake.hutHeight
        }
        #expect(ground.heightAsks == 2, "each spot was asked about once")
    }

    /// A stop goes down before the leg that fetches the graph under it, so
    /// nothing can name it from its path until that leg lands.
    @Test("a leg landing names the unnamed stops at its ends by their path")
    func aLandingLegNamesItsEnds() async {
        let ground = StubTrailStopGround(trail: .unread)
        let router = StubTrailLegRouter(answering: .snapped, holding: true)
        let maker = TrailDraftController(router: router, ground: ground)
        maker.setEditing(true)
        maker.appendWaypoint(at: Self.coordinate(Lake.hut))
        maker.appendWaypoint(at: Self.coordinate(Lake.chapel))
        await settleDelegateHop(until: "both stops to have found no graph") { ground.trailAsks == 2 }
        // Outside the macro, which cannot take a key path here.
        let nothingIsNamedYet = maker.draft.waypoints.allSatisfy(\.name.isEmpty)
        #expect(nothingIsNamedYet)

        ground.setTrail(.named("Rinnkendlsteig"))
        await router.release()

        await settleDelegateHop(until: "the path to name both stops") {
            maker.draft.waypoints.map(\.name) == ["Rinnkendlsteig", "Rinnkendlsteig"]
        }
    }

    @Test("a stop taken away while its path is being read leaves the next one to be named")
    func aStopTakenAwayMidQuestion() async throws {
        let ground = StubTrailStopGround(trail: .named("Rinnkendlsteig"))
        let gate = TestGate()
        ground.holdTrail(at: gate)
        let maker = TrailDraftController(ground: ground)
        maker.setEditing(true)
        maker.appendWaypoint(at: Self.coordinate(Lake.hut))
        maker.appendWaypoint(at: Self.coordinate(Lake.chapel))
        await settleDelegateHop(until: "the first stop's question to be out") { gate.isHolding }

        ground.setTrail(.named("Königsweg"))
        let first = try #require(maker.draft.waypoints.first?.id)
        maker.removeStop(id: first)
        gate.open()

        await settleDelegateHop(until: "the stop left standing to be named by its own path") {
            maker.draft.waypoints.map(\.name) == ["Königsweg"]
        }
    }
}
