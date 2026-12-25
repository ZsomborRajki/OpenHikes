//
//  TrailPlaceTests.swift
//  OpenHikesDataTests
//
//  The value a marked place is, and where along a line it sits.
//
//  The ordering is the half worth pinning. Nothing on screen says which
//  segment of a route a place was measured against — the list shows a
//  distance and the callout shows the same one — so a place attached to the
//  wrong crossing of a trail that doubles back looks exactly like a place
//  attached to the right one, and the only thing that can tell them apart is
//  a test that knows the geometry.
//

import CoreLocation
import Foundation
@testable import OpenHikesData
import RealModule
import Testing

@Suite("Trail places")
struct TrailPlaceTests {
    /// A north-running line at a longitude nothing else here uses, so a
    /// projection that fell through to a default would land visibly elsewhere.
    private enum Line {
        static let longitude = 12.98
        static let south = 47.60
        static let north = 47.62
    }

    private static func route(from south: Double, to north: Double) -> [RouteCoordinate] {
        [
            RouteCoordinate(latitude: south, longitude: Line.longitude),
            RouteCoordinate(latitude: north, longitude: Line.longitude),
        ]
    }

    private static func place(
        _ latitude: Double,
        _ longitude: Double = Line.longitude,
        name: String = "",
        symbol: TrailPlaceSymbol? = nil
    ) -> TrailPlace {
        TrailPlace(latitude: latitude, longitude: longitude, name: name, symbol: symbol)
    }

    // MARK: What it draws

    /// A place that claims nothing draws a plain pin rather than being given
    /// one of the eight — see ``TrailPlace`` for why an unstated symbol is a
    /// state rather than a missing value.
    @Test("a place with no symbol draws a plain pin")
    func placesWithNoSymbolDrawAPlainPin() {
        #expect(Self.place(Line.south).systemImageName == "mappin")
        #expect(Self.place(Line.south, symbol: .summit).systemImageName != "mappin")
    }

    /// They are a search's, and a drawing or a kept answer has the place as it
    /// was drawn.
    @Test("the kinds a search read are not written down with the place, nor saved on a hike")
    func theKindsReadAreNotKept() throws {
        var place = Self.place(Line.south)
        place.symbol = .viewpoint
        place.osm = TrailPlaceOSM(elementType: "node", elementID: 1, kinds: [.summit, .viewpoint])
        var kept = place
        kept.osm?.kinds = []

        let written = try JSONDecoder().decode(TrailPlace.self, from: JSONEncoder().encode(place))

        #expect(written == kept)
        #expect(TrailPoint(hikeID: UUID(), place: place).place == kept)
    }

    /// The raw value is the stored id *and* the GPX `<sym>`, so it is the one
    /// string in this type that may never be translated or renamed.
    @Test("a symbol's raw value round-trips")
    func symbolRawValuesRoundTrip() {
        for symbol in TrailPlaceSymbol.allCases {
            #expect(TrailPlaceSymbol.named(symbol.rawValue) == symbol)
        }
        #expect(TrailPlaceSymbol.named("") == nil)
        #expect(TrailPlaceSymbol.named("Cave") == nil, "a case this build does not know is not a crash")
    }

    // MARK: Where it sits

    @Test("places are ordered by how far along the line they are met")
    func placesAreOrderedAlongTheLine() {
        let route = Self.route(from: Line.south, to: Line.north)
        let far = Self.place(Line.north - 0.002, name: "Far")
        let near = Self.place(Line.south + 0.002, name: "Near")

        let ordered = TrailPlaceOrder.ordered([far, near], along: route)

        #expect(ordered.map(\.place.name) == ["Near", "Far"])
        let first = ordered[0].anchor
        let second = ordered[1].anchor
        #expect(first != nil)
        #expect(second != nil)
        #expect((first?.distanceAlongRouteMeters ?? 0) < (second?.distanceAlongRouteMeters ?? 0))
    }

    /// A place a hiker dropped a long way from their line is not *at* any
    /// distance along it, and a row claiming otherwise would be worse than one
    /// that says nothing — see ``TrailPlaceAnchor/describableOffRouteMeters``.
    @Test("a place far off the line carries no distance")
    func placesFarOffTheLineCarryNoDistance() {
        let route = Self.route(from: Line.south, to: Line.north)
        // About a kilometre east of the line, which is four times the bound.
        let aside = Self.place(Line.south + 0.01, Line.longitude + 0.0134, name: "Aside")

        let ordered = TrailPlaceOrder.ordered([aside], along: route)

        #expect(ordered.count == 1)
        #expect(ordered[0].anchor == nil, "a figure nobody should read is worse than none")
        // How far *off* it is still holds, and is what *Places Around Trail*
        // sorts and filters by.
        let off = ordered[0].offRouteMeters ?? 0
        #expect(off > 900 && off < 1100)
        #expect(!ordered[0].isOnTheLine)
    }

    /// Marking a place before drawing anything is a reasonable thing to do
    /// first, so it has to survive having nothing to be measured against.
    @Test("places with no line keep the order they were marked in")
    func placesWithNoLineKeepTheirOrder() {
        let ordered = TrailPlaceOrder.ordered(
            [Self.place(Line.north, name: "First"), Self.place(Line.south, name: "Second")],
            along: []
        )

        #expect(ordered.map(\.place.name) == ["First", "Second"])
        #expect(ordered.allSatisfy { $0.anchor == nil })
    }

    /// What a screen holding anchors measured earlier draws while a newly
    /// marked place is still being measured: the measured ones in order, and
    /// the new one after them rather than at a guessed distance.
    @Test("a place not yet measured sorts after the measured ones")
    func unmeasuredPlaceSortsLast() {
        let route = Self.route(from: Line.south, to: Line.north)
        let far = Self.place(Line.north - 0.002, name: "Far")
        let near = Self.place(Line.south + 0.002, name: "Near")
        let fresh = Self.place(Line.south + 0.001, name: "Fresh")
        let measured = TrailPlaceOrder.anchors(of: [far, near], along: route)

        let ordered = TrailPlaceOrder.ordered([fresh, far, near], anchors: measured)

        #expect(ordered.map(\.place.name) == ["Near", "Far", "Fresh"])
        #expect(ordered.last?.anchor == nil)
        #expect(ordered.last?.offRouteMeters == nil)
        #expect(
            TrailPlaceOrder.ordered([far, near], anchors: measured)
                == TrailPlaceOrder.ordered([far, near], along: route)
        )
    }

    /// The sort compares the distance alone and leaves a tie to
    /// `sorted(by:)` being stable, so this is what holds a tie in place. The
    /// viewpoint is too far off to be described by its crossing, and is still
    /// put where that crossing is rather than last.
    @Test("places at the same distance keep the order they were marked in")
    func placesAtTheSameDistanceKeepTheirOrder() {
        let spring = Self.place(Line.south, name: "Spring")
        let gate = Self.place(Line.south, name: "Gate")
        let bench = Self.place(Line.south, name: "Bench")
        let viewpoint = Self.place(Line.south, name: "Viewpoint")
        let hut = Self.place(Line.south, name: "Hut")
        let cairn = Self.place(Line.south, name: "Cairn")
        let onTheLine = TrailPlaceAnchor(distanceAlongRouteMeters: 600, offRouteMeters: 0)
        let anchors = [
            spring.id: onTheLine,
            gate.id: TrailPlaceAnchor(distanceAlongRouteMeters: 100, offRouteMeters: 0),
            bench.id: onTheLine,
            viewpoint.id: TrailPlaceAnchor(distanceAlongRouteMeters: 300, offRouteMeters: 800),
            hut.id: onTheLine,
            cairn.id: onTheLine,
        ]

        let ordered = TrailPlaceOrder.ordered([spring, gate, bench, viewpoint, hut, cairn], anchors: anchors)

        #expect(ordered.map(\.place.name) == ["Gate", "Viewpoint", "Spring", "Bench", "Hut", "Cairn"])
        #expect(ordered.map { $0.anchor != nil } == [true, false, true, true, true, true])
        #expect(ordered[1].offRouteMeters == anchors[viewpoint.id]?.offRouteMeters)
    }

    /// Several places not yet measured all sort as one, after the measured
    /// ones, so only `sorted(by:)` being stable keeps them in marked order.
    @Test("places not yet measured keep the order they were marked in")
    func unmeasuredPlacesKeepTheirOrder() {
        let route = Self.route(from: Line.south, to: Line.north)
        let far = Self.place(Line.north - 0.002, name: "Far")
        let near = Self.place(Line.south + 0.002, name: "Near")
        let measured = TrailPlaceOrder.anchors(of: [far, near], along: route)
        let first = Self.place(Line.north, name: "First")
        let second = Self.place(Line.south, name: "Second")
        let third = Self.place(Line.south + 0.01, name: "Third")

        let ordered = TrailPlaceOrder.ordered([first, far, second, near, third], anchors: measured)

        #expect(ordered.map(\.place.name) == ["Near", "Far", "First", "Second", "Third"])
        #expect(ordered.suffix(3).allSatisfy { $0.anchor == nil && $0.offRouteMeters == nil })
    }

    /// Nearest to the line wins, not first along it. A trail that doubles back
    /// passes a spot twice, and the crossing the hiker means is the one it
    /// actually touches.
    @Test("a place on a trail that doubles back takes the nearer crossing")
    func doublingBackTakesTheNearerCrossing() throws {
        // North, then back south a little to the east: the return leg passes
        // much closer to the place than the outward one does.
        let route = [
            RouteCoordinate(latitude: Line.south, longitude: Line.longitude),
            RouteCoordinate(latitude: Line.north, longitude: Line.longitude),
            RouteCoordinate(latitude: Line.south, longitude: Line.longitude + 0.004),
        ]
        let beside = Self.place(Line.south + 0.002, Line.longitude + 0.0035)

        let anchors = TrailPlaceOrder.anchors(of: [beside], along: route)
        let anchor = try #require(anchors[beside.id])

        // The outward leg is ~260 m away at that latitude; the return leg is a
        // few tens of metres. The nearer one is what the figure is measured on,
        // which puts the place late along the line rather than early.
        let total = RouteGeometry.distanceMeters(
            from: route[0].clCoordinate,
            to: route[1].clCoordinate
        )
        #expect(anchor.distanceAlongRouteMeters > total, "the return leg is the nearer crossing")
        #expect(anchor.describesTheRoute)
    }

    /// A pause is not distance and not trail (see ``RouteBoundary``): the leg
    /// between the fix before it and the fix after it was driven, not walked.
    /// So a place beside the drive is not on the hike, and a place past it is
    /// as far along as the walking that reached it, which is the figure the
    /// hike's distance and its chart use.
    @Test("a paused leg is not part of the line a place is measured along")
    func pausedLegIsNotMeasuredAlong() throws {
        // A thousandth of a degree north, a pause across nine more, then one.
        let step = 0.001
        let route = [0, 1, 10, 11].map { offset in
            RouteCoordinate(
                latitude: Line.south + Double(offset) * step,
                longitude: Line.longitude,
                boundary: offset == 10 ? .paused : nil
            )
        }
        let inTheCarPark = Self.place(Line.south + 5 * step)
        let pastIt = Self.place(Line.south + 10.5 * step)

        let anchors = TrailPlaceOrder.anchors(of: [inTheCarPark, pastIt], along: route)

        let carPark = try #require(anchors[inTheCarPark.id])
        #expect(!carPark.describesTheRoute)
        #expect(TrailPlaceOrder.touched([inTheCarPark], along: route).isEmpty)

        let walked = RouteGeometry.distanceMeters(from: route[0].clCoordinate, to: route[1].clCoordinate)
        let past = try #require(anchors[pastIt.id])
        #expect(past.distanceAlongRouteMeters.isApproximatelyEqual(to: 1.5 * walked, absoluteTolerance: 1))
    }

    // MARK: What a save keeps

    /// A save keeps the places the line passes and nothing a search merely
    /// found near it — see ``TrailPlaceAnchor/touchedOffRouteMeters``.
    ///
    /// At this latitude a thousandth of a degree of longitude is about 75 m,
    /// so the two are either side of the bound with room to spare.
    @Test("only the places the line passes are touched")
    func onlyPlacesOnTheLineAreTouched() {
        let route = Self.route(from: Line.south, to: Line.north)
        let onIt = Self.place(Line.south + 0.004, name: "Spring")
        let byTheDoor = Self.place(Line.south + 0.008, Line.longitude + 0.0004, name: "Hut")
        let upASidePath = Self.place(Line.south + 0.012, Line.longitude + 0.001, name: "Viewpoint")
        let acrossTheValley = Self.place(Line.north, Line.longitude + 0.0134, name: "Summit")

        let touched = TrailPlaceOrder.touched(
            [acrossTheValley, byTheDoor, upASidePath, onIt],
            along: route
        )

        // In the order they were given: ordering is ``ordered(_:along:)``'s job,
        // and a save writes rows that are ranked when they are read.
        #expect(touched.map(\.name) == ["Hut", "Spring"])
    }

    /// Nothing is on a line that is not there.
    @Test("no place is touched by a route of fewer than two points")
    func nothingIsTouchedWithoutALine() {
        let spring = Self.place(Line.south)

        #expect(TrailPlaceOrder.touched([spring], along: []).isEmpty)
        #expect(TrailPlaceOrder.touched([spring], along: [spring.routeCoordinate]).isEmpty)
    }
}

private extension RouteCoordinate {
    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
