//
//  RouteStyleTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI
import Testing

@Suite("Route style")
struct RouteStyleTests {
    @Test("following a hike adopts its appearance immediately")
    func followAdoptsAppearance() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { hike in
            hike.tintHex = "#FF0000FF"
            hike.routeWidth = 9
            hike.routeLinePattern = .dotted
            hike.routeBorderHex = "#FFFFFFFF"
        }
        let style = RouteStyle()

        style.follow(hike)
        #expect(style.tint == hike.tint)
        #expect(style.width == 9)
        #expect(style.pattern == .dotted)
        #expect(style.border == Color(hex: "#FFFFFFFF"))
    }

    /// A route drawn before its hike is followed must not inherit the last
    /// one's color.
    @Test("clearing the selection returns to the defaults")
    func clearingResetsToDefaults() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { hike in
            hike.tintHex = "#FF0000FF"
            hike.routeLinePattern = .arrowheads
            hike.routeBorderHex = "#000000FF"
        }
        let style = RouteStyle()
        style.follow(hike)

        style.follow(nil)
        #expect(style.tint == RouteStyle.defaultTint)
        #expect(style.width == RouteStyle.defaultWidth)
        #expect(style.pattern == RouteStyle.defaultPattern)
        #expect(style.border == nil, "the map's own")

        // And the hike it used to follow can no longer reach it.
        let map = ObservationCounter { _ = style.tint }
        await map.settle()
        hike.tintHex = "#0000FFFF"
        await map.settle()
        #expect(map.count == 0, "a cleared style has no hike left to hear from")
        #expect(style.tint == RouteStyle.defaultTint)
    }

    /// SwiftData does not filter a same-value write, so `RouteStyle` applies it,
    /// and Observation drops the equal values there:
    /// `RenderIsolationTests+Observation.swift` holds both. Were SwiftData to
    /// filter it, the zero below would measure nothing, so the write is shown to
    /// arrive first.
    @Test("an unchanged appearance doesn't wake the map")
    func unchangedWriteIsFiltered() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.tintHex = "#FF0000FF" }
        let style = RouteStyle()
        style.follow(hike)
        let map = ObservationCounter {
            _ = style.tint
            _ = style.width
        }
        let tracker = ObservationCounter { _ = hike.tintHex }
        await map.settle()

        hike.tintHex = "#FF0000FF"
        hike.routeWidth = hike.routeWidth
        await map.settle()
        #expect(tracker.count == 1, "precondition: the same-value write reaches the tracker")
        #expect(map.count == 0)

        hike.tintHex = "#00FF00FF"
        await map.settle()
        #expect(map.count == 1, "a real change must still get through")
    }

    /// Following again applies synchronously, so the zero here is about what
    /// `RouteStyle` publishes and not about whether anything reached it.
    @Test("restating the same appearance publishes nothing")
    func refollowingTheSameHikeIsSilent() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { hike in
            hike.tintHex = "#FF0000FF"
            hike.routeWidth = 9
            hike.routeLinePattern = .dashed
        }
        let style = RouteStyle()
        style.follow(hike)
        let map = ObservationCounter {
            _ = style.tint
            _ = style.width
            _ = style.pattern
        }
        await map.settle()

        style.follow(hike)
        await map.settle()
        #expect(map.count == 0, "apply ran with values it is already publishing")
        #expect(style.tint == hike.tint)
        #expect(style.width == 9)
        #expect(style.pattern == .dashed)

        hike.routeWidth = 4
        style.follow(hike)
        await map.settle()
        #expect(map.count == 1, "and a restatement that differs does publish")
        #expect(style.width == 4)
    }

    /// The old hike's callback cannot be cancelled, so it has to find itself
    /// stale: by `generation`, or by reading `trackedHike` again. This fails only
    /// with both removed, and then on the values, never on the count, so it is no
    /// evidence that either one can go.
    @Test("a hike that is no longer selected can't restyle the route")
    func staleFollowIsIgnored() async throws {
        let context = try Fixture.modelContext()
        let previous = Fixture.hike(in: context, title: "Previous") { $0.tintHex = "#FF0000FF" }
        let current = Fixture.hike(in: context, title: "Current") { hike in
            hike.tintHex = "#0000FFFF"
            hike.routeWidth = 7
        }
        let style = RouteStyle()
        style.follow(previous)
        let map = ObservationCounter {
            _ = style.tint
            _ = style.width
        }
        await map.settle()

        // The write lands while `previous` is still the followed hike, so its
        // callback is already scheduled when the selection moves on.
        previous.tintHex = "#00FF00FF"
        style.follow(current)
        await map.settle()

        #expect(map.count == 1)
        #expect(style.tint == current.tint, "the stale callback must not repaint in the old colour")
        #expect(style.width == 7)

        // …and the old hike stays disconnected from then on.
        previous.routeWidth = 12
        await map.settle()
        #expect(map.count == 1, "the previous hike must not reach the style at all")
        #expect(style.width == 7)
    }

    /// Picked while the hike is followed, so it has to arrive through the
    /// registration and not only on the next selection.
    @Test("a border picked while following reaches the style")
    func borderWriteReachesTheStyle() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let style = RouteStyle()
        style.follow(hike)
        #expect(style.border == nil, "a new hike starts with the map's own border")

        hike.routeBorderHex = "#FFFFFFFF"
        await settleDelegateHop(until: "the border to reach the style") {
            style.border == Color(hex: "#FFFFFFFF")
        }
    }

    /// What *Use Map Default* writes. A white picked over a dark map looks
    /// like the map's own there, so only the stored value tells them apart.
    @Test("a border given back to the map follows it again")
    func borderGivenBackToTheMap() async throws {
        let hike = Fixture.hike(in: try Fixture.modelContext()) { $0.routeBorderHex = "#FFFFFFFF" }
        let style = RouteStyle()
        style.follow(hike)
        #expect(style.border != nil, "precondition")

        hike.routeBorderHex = RouteBorder.noneHex
        await settleDelegateHop(until: "the map's own border to reach the style") { style.border == nil }
        #expect(hike.routeBorder(onDarkMap: false) == .black)
        #expect(hike.routeBorder(onDarkMap: true) == .white)
    }

    /// What *Route Style* previews the line in has to be what the map draws
    /// it in, whichever map that is.
    @Test("a hike is outlined in the border picked for it, and in the map's own until then")
    func borderIsTheMapsUntilPicked() throws {
        let hike = Fixture.hike(in: try Fixture.modelContext())
        #expect(hike.routeBorder(onDarkMap: false) == .black)
        #expect(hike.routeBorder(onDarkMap: true) == .white)

        hike.routeBorderHex = "#000000FF"
        let picked = try #require(hike.pickedRouteBorder)
        #expect([false, true].allSatisfy { hike.routeBorder(onDarkMap: $0) == picked })
    }

    /// The second write lands while no registration is armed, so the callback has
    /// to read the hike again and not carry a value.
    @Test("two writes in one turn converge on the last")
    func coalescedWritesConverge() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let style = RouteStyle()
        style.follow(hike)

        hike.routeWidth = 6
        hike.routeWidth = 11
        await settleDelegateHop(until: "the coalesced writes to reach the style") {
            style.width == 11
        }
        #expect(style.width == 11)
    }
}
