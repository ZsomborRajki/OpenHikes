//
//  MapCoordinatorTests+CommunityRoutes.swift
//  OpenHikesTests
//
//  The shared hikes' lines on the map. Their markers are in
//  `MapCoordinatorTests+CommunityPins.swift`, and the tap gesture with the
//  order it asks the lines in is in `MapCoordinatorTests+RouteTap.swift`.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing
#if canImport(UIKit)
import UIKit
#endif

extension MapCoordinatorTests {
    private enum Area {
        /// The middle of ``communityRegion(latitude:longitude:spanMeters:)``.
        static let latitude: Double = 47.63
        static let longitude: Double = 12.86
        /// How far south of the middle a line starts, and how far north each
        /// of its points steps, so that it crosses the middle of that region.
        static let lineOrigin = 0.02
        static let lineStep = 0.005
        static let linePoints = 9
        /// How much wider than that region a camera has to be to hold a whole
        /// line.
        static let wideningFactor = 4.0
    }

    private static func line(offsetting longitude: Double = 0) -> [RouteCoordinate] {
        (0..<Area.linePoints).map { index in
            RouteCoordinate(
                latitude: Area.latitude - Area.lineOrigin + Double(index) * Area.lineStep,
                longitude: Area.longitude + longitude
            )
        }
    }

    private func browserWithLines(
        _ listings: [CommunityListing],
        outlines: [String: [RouteCoordinate]]
    ) async -> CommunityBrowser {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success(listings)
        transport.outlinesResult = .success(outlines)
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        return browser
    }

    // MARK: - Drawing them

    @Test("published hikes become lines on the map")
    func listingsBecomeOverlays() async {
        let browser = await browserWithLines(
            [.stub(id: "ridge"), .stub(id: "summit", submissionID: "submission-2")],
            outlines: ["ridge": Self.line(), "summit": Self.line(offsetting: 0.02)]
        )
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }

        await settle(until: "the shared hikes' lines to reach the map") {
            coordinator.communityRoutes.count == 2
        }
        #expect(coordinator.communityRoutes.map(\.line.id) == ["ridge", "summit"])
        let drawn = coordinator.communityRoutes.map(\.polyline)
        #expect(drawn.allSatisfy { polyline in map.overlays.contains { $0 === polyline } })
    }

    /// The community tab stays selected under the maker, so nothing else takes
    /// the lines off: see
    /// ``MapView/Coordinator/withdrawCommunityForDrawing(_:on:)``.
    @Test("drawing a trail takes the shared hikes off the map, and closing the maker brings them back")
    func drawingATrailWithdrawsTheSharedHikes() async {
        let browser = await browserWithLines(
            [.stub(id: "ridge")],
            outlines: ["ridge": Self.line()]
        )
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the line and its pin to reach the map") {
            coordinator.communityRoutes.count == 1 && coordinator.communityAnnotations.count == 1
        }
        let shared = coordinator.communityRoutes.map(\.polyline)

        trailMaker.setEditing(true)
        await settle(until: "the maker to take the shared hikes off the map") {
            coordinator.communityRoutes.isEmpty && coordinator.communityAnnotations.isEmpty
        }
        #expect(!map.overlays.contains { overlay in shared.contains { $0 === overlay } })
        #expect(!map.annotations.contains { $0 is CommunityMapAnnotation })
        #expect(browser.routeLines.count == 1, "the tab's answer is kept, only not drawn")

        trailMaker.setEditing(false)
        await settle(until: "closing the maker to bring them back") {
            coordinator.communityRoutes.count == 1 && coordinator.communityAnnotations.count == 1
        }
        let restored = coordinator.communityRoutes.map(\.polyline)
        #expect(restored.allSatisfy { polyline in map.overlays.contains { $0 === polyline } })
    }

    @Test("a shared hike's line is drawn faded")
    func aSharedLineIsFaded() async throws {
        let browser = await browserWithLines(
            [.stub(id: "ridge")],
            outlines: ["ridge": Self.line()]
        )
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }

        let polyline = try #require(coordinator.communityRoutes.first?.polyline)
        let renderer = try #require(
            coordinator.mapView(map, rendererFor: polyline) as? MKPolylineRenderer
        )
        #if os(iOS)
        let alpha = try #require(renderer.strokeColor?.cgColor.alpha)
        #expect(alpha < 1, "a stranger's trail must not read as the hiker's own")
        // The outline fades with the line, or it would be the one part of it
        // that has not.
        let border = try #require((renderer as? BorderedPolylineRenderer)?.borderColor)
        #expect(border.copy(alpha: 1) == MapView.Coordinator.defaultBorderColor)
        #expect(border.alpha == alpha)
        #endif
    }

    @Test("the open preview's line is drawn at full strength")
    func thePreviewedLineIsEmphasized() async throws {
        let listing = CommunityListing.stub(id: "ridge")
        let browser = await browserWithLines([listing], outlines: ["ridge": Self.line()])
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }

        browser.previewOpened(listing)
        browser.previewLoaded(Self.line(), of: listing)
        await settle(until: "the preview's own route to replace the outline") {
            coordinator.communityRoutes.first?.line.isPreviewed == true
        }

        #expect(coordinator.communityRoutes.count == 1, "one trail, not two versions of it")
        let polyline = try #require(coordinator.communityRoutes.first?.polyline)
        let renderer = try #require(
            coordinator.mapView(map, rendererFor: polyline) as? MKPolylineRenderer
        )
        #if os(iOS)
        #expect(renderer.strokeColor?.cgColor.alpha == 1)
        #expect((renderer as? BorderedPolylineRenderer)?.borderColor == MapView.Coordinator.defaultBorderColor)
        #endif
    }

    #if os(iOS)
    /// `MapCoordinatorTests+LineOutlines.swift` says how the map is turned.
    @Test(
        "a shared line is outlined in black on a light map and in white on a dark one",
        arguments: [UIUserInterfaceStyle.light, .dark]
    )
    func sharedLineOutlineFollowsTheMap(style: UIUserInterfaceStyle) async throws {
        let listing = CommunityListing.stub(id: "ridge")
        let browser = await browserWithLines([listing], outlines: ["ridge": Self.line()])
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        map.overrideUserInterfaceStyle = style
        defer { detach(map) }
        await settle(until: "the line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }
        let faded = try #require(coordinator.communityRoutes.first?.polyline)
        let fadedRenderer = try #require(
            coordinator.mapView(map, rendererFor: faded) as? BorderedPolylineRenderer
        )
        let fadedBorder = try #require(fadedRenderer.borderColor)
        #expect(fadedBorder.copy(alpha: 1)?.components == Self.mapOutline(on: style))
        #expect(fadedBorder.alpha == MapView.Coordinator.communityRouteAlpha, "faded with the line")

        browser.previewOpened(listing)
        browser.previewLoaded(Self.line(), of: listing)
        await settle(until: "the preview's own route to replace the outline") {
            coordinator.communityRoutes.first?.line.isPreviewed == true
        }
        let previewed = try #require(coordinator.communityRoutes.first?.polyline)
        let previewedRenderer = try #require(
            coordinator.mapView(map, rendererFor: previewed) as? BorderedPolylineRenderer
        )
        #expect(previewedRenderer.borderColor?.components == Self.mapOutline(on: style), "at full strength")
    }

    /// A renderer holds the colors it was given, so a line already drawn has
    /// to be told.
    @Test("a shared line already drawn takes the new outline when the map turns over")
    func sharedLineOutlineFollowsAMapThatTurnsOver() async throws {
        let browser = await browserWithLines([.stub(id: "ridge")], outlines: ["ridge": Self.line()])
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        map.overrideUserInterfaceStyle = .light
        map.updateTraitsIfNeeded()
        defer { detach(map) }
        await settle(until: "the line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }
        let polyline = try #require(coordinator.communityRoutes.first?.polyline)
        let renderer = try #require(coordinator.mapView(map, rendererFor: polyline) as? BorderedPolylineRenderer)
        #expect(renderer.borderColor?.copy(alpha: 1)?.components == Self.mapOutline(on: .light), "precondition")

        map.overrideUserInterfaceStyle = .dark
        map.updateTraitsIfNeeded()
        await settle(until: "the drawn line's outline to turn white") {
            renderer.borderColor?.copy(alpha: 1)?.components == Self.mapOutline(on: .dark)
        }
        #expect(renderer.borderColor?.alpha == MapView.Coordinator.communityRouteAlpha, "still faded")
    }
    #endif

    /// The camera starts wide enough to hold the whole line, because on the
    /// map is not the same as in view: the sheet can cover it.
    @Test("opening a preview frames a route that was already fully on screen")
    func aPreviewFramesARouteThatWasAlreadyVisible() async throws {
        #if os(iOS)
        let listing = CommunityListing.stub(id: "ridge")
        let browser = await browserWithLines([listing], outlines: ["ridge": Self.line()])
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }
        var wide = communityRegion()
        wide.span.latitudeDelta *= Area.wideningFactor
        wide.span.longitudeDelta *= Area.wideningFactor
        map.setRegion(wide, animated: false)
        let outline = try #require(coordinator.communityRoutes.first?.polyline)
        #expect(
            map.visibleMapRect.contains(outline.boundingMapRect),
            "precondition: the whole route is on screen before the preview opens"
        )
        let before = map.visibleMapRect

        browser.previewOpened(listing)
        browser.previewLoaded(Self.line(), of: listing)
        // The camera is part of the wait, because the line arriving is what
        // asks for the move.
        await settle(until: "the map to frame the preview") {
            coordinator.communityRoutes.first?.line.isPreviewed == true
                && before.size.height != map.visibleMapRect.size.height
        }

        let previewed = try #require(coordinator.communityRoutes.first?.polyline)
        let rect = previewed.boundingMapRect
        let north = map.convert(MKMapPoint(x: rect.minX, y: rect.minY).coordinate, toPointTo: map)
        let south = map.convert(MKMapPoint(x: rect.maxX, y: rect.maxY).coordinate, toPointTo: map)
        let sheetTop = map.bounds.height
            * (1 - MapView.Coordinator.assumedMiddleDetentShare)
        #expect(max(north.y, south.y) <= sheetTop, "and frames it into the map the sheet is not over")
        #expect(min(north.y, south.y) >= 0)
        #endif
    }

    @Test("shared lines are drawn beneath the hiker's own route")
    func sharedLinesAreUnderneath() async throws {
        let browser = await browserWithLines(
            [.stub(id: "ridge")],
            outlines: ["ridge": Self.line()]
        )
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route(), community: browser)
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        // A selection reaches MapKit through an update, not when the map is
        // built.
        view.update(map, coordinator)
        await settle(until: "the line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }

        let shared = try #require(coordinator.communityRoutes.first?.polyline)
        let own = try #require(coordinator.routeOverlay)
        let sharedIndex = try #require(map.overlays.firstIndex { $0 === shared })
        let ownIndex = try #require(map.overlays.firstIndex { $0 === own })
        #expect(sharedIndex < ownIndex, "the hiker's own route draws over a suggestion")
    }

    /// Asked against the tile overlay and not a level: the tiles are opaque
    /// and at `.aboveLabels`, so a line on any lower level passes the test
    /// above and is painted over.
    @Test("shared lines are drawn above the tiles that replace the base map")
    func sharedLinesAreAboveTheBaseMap() async throws {
        let browser = await browserWithLines(
            [.stub(id: "ridge")],
            outlines: ["ridge": Self.line()]
        )
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }

        let tiles = try #require(coordinator.tileOverlay)
        let shared = try #require(coordinator.communityRoutes.first?.polyline)
        let drawn = map.overlays(in: .aboveLabels)
        let tilesIndex = try #require(drawn.firstIndex { $0 === tiles })
        let sharedIndex = try #require(
            drawn.firstIndex { $0 === shared },
            "a line below the opaque tile overlay is a line nobody can see"
        )
        #expect(sharedIndex > tilesIndex)
    }

    /// `insertOverlay(_:above:)` inserts *just* above what it is given, so a
    /// loop naming one base for every line would stack them in reverse.
    @Test("the lines keep their order on the map")
    func linesKeepTheirOrder() async throws {
        let browser = await browserWithLines(
            [.stub(id: "ridge"), .stub(id: "summit", submissionID: "submission-2")],
            outlines: ["ridge": Self.line(), "summit": Self.line(offsetting: 0.02)]
        )
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "both lines to reach the map") {
            coordinator.communityRoutes.count == 2
        }

        let drawn = map.overlays(in: .aboveLabels)
        let lines = coordinator.communityRoutes.map(\.polyline)
        let first = try #require(drawn.firstIndex { $0 === lines[0] })
        let second = try #require(drawn.firstIndex { $0 === lines[1] })
        #expect(first < second, "the last line is the one that draws on top")
    }

    @Test("republishing the same lines rebuilds nothing")
    func identicalLinesAreNotRebuilt() async throws {
        let browser = await browserWithLines(
            [.stub(id: "ridge")],
            outlines: ["ridge": Self.line()]
        )
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }
        let first = try #require(coordinator.communityRoutes.first?.polyline)

        coordinator.applyCommunityRoutes(browser.routeLines, on: map)

        #expect(coordinator.communityRoutes.first?.polyline === first)
    }

    // MARK: - Tapping one

    @Test("a tap on a line finds the hike it belongs to")
    func aTapOnALineFindsItsHike() async {
        let browser = await browserWithLines(
            [.stub(id: "ridge")],
            outlines: ["ridge": Self.line()]
        )
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }
        // A screen point means nothing until the map looks at the line, and
        // nothing has moved the camera here.
        map.setRegion(communityRegion(), animated: false)
        let onTheLine = map.convert(
            CLLocationCoordinate2D(latitude: Area.latitude, longitude: Area.longitude),
            toPointTo: map
        )

        let listing = coordinator.communityListing(forTapAt: onTheLine, in: map)

        #expect(listing?.id == "ridge")
    }

    @Test("a tap away from every line finds nothing")
    func aTapOnEmptyMapFindsNothing() async {
        let browser = await browserWithLines(
            [.stub(id: "ridge")],
            outlines: ["ridge": Self.line()]
        )
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        await settle(until: "the line to reach the map") {
            !coordinator.communityRoutes.isEmpty
        }
        map.setRegion(communityRegion(), animated: false)
        let wellAway = map.convert(
            CLLocationCoordinate2D(
                latitude: Area.latitude,
                longitude: Area.longitude + communityRegion().span.longitudeDelta
            ),
            toPointTo: map
        )

        #expect(coordinator.communityListing(forTapAt: wellAway, in: map) == nil)
    }

    @Test("a tap finds nothing when no lines are drawn")
    func aTapFindsNothingWithoutLines() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        #expect(coordinator.communityListing(forTapAt: CGPoint(x: 100, y: 100), in: map) == nil)
    }
}
