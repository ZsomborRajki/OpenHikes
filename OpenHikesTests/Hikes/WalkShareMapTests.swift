//
//  WalkShareMapTests.swift
//  OpenHikesTests
//
//  The trail on a map for a share card, as far as a suite may go: how much
//  ground the card shows and where the trail falls on it, and the picture
//  drawn when there is no map to be had. The map itself is Apple's, asked for
//  over the network, which no suite does — see *Deliberate test seams* in
//  `AGENTS.md`.
//

import CoreGraphics
import CoreLocation
import MapKit
@testable import OpenHikes
import RealModule
import Testing
import UIKit

@Suite("Walk share map")
struct WalkShareMapTests {
    private static func box(_ coordinates: [CLLocationCoordinate2D]) throws -> TileBoundingBox {
        try #require(TileBoundingBox(route: coordinates))
    }

    /// Where `coordinate` falls on a card of `size` showing `rect`.
    private static func point(
        of coordinate: CLLocationCoordinate2D,
        in rect: MKMapRect,
        on size: CGSize
    ) -> CGPoint {
        let world = MKMapSize.world.width
        let mapPoint = MKMapPoint(coordinate)
        // Measured eastwards from the rect's west edge, as the rect is.
        var across = mapPoint.x - rect.minX
        if across < 0 { across += world }
        return CGPoint(
            x: across / rect.width * size.width,
            y: (mapPoint.y - rect.minY) / rect.height * size.height
        )
    }

    @Test("the map is the card's shape, and the trail fills the frame left for it", arguments: WalkShareFormat.allCases)
    func trailFillsItsFrame(format: WalkShareFormat) throws {
        let size = WalkShareMap.pointSize(for: format)
        // Taller than wide by far, so its height is what fills the frame.
        let south = CLLocationCoordinate2D(latitude: 47.5, longitude: 12.95)
        let north = CLLocationCoordinate2D(latitude: 47.6, longitude: 12.97)
        let rect = WalkShareMap.mapRect(around: try Self.box([south, north]), on: size)
        let frame = WalkShareMap.trailFrame(on: size)

        #expect((rect.width / rect.height).isApproximatelyEqual(to: size.width / size.height, absoluteTolerance: 1e-9))
        let top = Self.point(of: north, in: rect, on: size)
        let bottom = Self.point(of: south, in: rect, on: size)
        #expect(top.y.isApproximatelyEqual(to: frame.minY, absoluteTolerance: 0.5))
        #expect(bottom.y.isApproximatelyEqual(to: frame.maxY, absoluteTolerance: 0.5))
        #expect(((top.x + bottom.x) / 2).isApproximatelyEqual(to: frame.midX, absoluteTolerance: 0.5), "centred")
        #expect(top.x <= frame.maxX && bottom.x >= frame.minX)
    }

    @Test("a walk round one field still shows the ground around it")
    func shortTrailKeepsItsSurroundings() throws {
        let size = WalkShareMap.pointSize(for: .story)
        let here = CLLocationCoordinate2D(latitude: 47.5, longitude: 12.95)
        let rect = WalkShareMap.mapRect(around: try Self.box([here, here]), on: size)
        let frame = WalkShareMap.trailFrame(on: size)

        let metersAcrossFrame = rect.width / size.width * min(frame.width, frame.height)
            * MKMetersPerMapPointAtLatitude(here.latitude)
        #expect(metersAcrossFrame.isApproximatelyEqual(to: WalkShareMap.minimumSpanMeters, relativeTolerance: 1e-6))
        let center = Self.point(of: here, in: rect, on: size)
        #expect(center.x.isApproximatelyEqual(to: frame.midX, absoluteTolerance: 0.5))
        #expect(center.y.isApproximatelyEqual(to: frame.midY, absoluteTolerance: 0.5))
    }

    @Test("a trail across the antimeridian is the few kilometers it covers")
    func antimeridianIsNotTheWorld() throws {
        let size = WalkShareMap.pointSize(for: .square)
        let west = CLLocationCoordinate2D(latitude: -16.8, longitude: 179.98)
        let east = CLLocationCoordinate2D(latitude: -16.8, longitude: -179.98)
        let rect = WalkShareMap.mapRect(around: try Self.box([west, east]), on: size)

        #expect(rect.width < MKMapSize.world.width / 1000)
        let frame = WalkShareMap.trailFrame(on: size)
        let left = Self.point(of: west, in: rect, on: size)
        let right = Self.point(of: east, in: rect, on: size)
        #expect(left.x.isApproximatelyEqual(to: frame.minX, absoluteTolerance: 0.5))
        #expect(right.x.isApproximatelyEqual(to: frame.maxX, absoluteTolerance: 0.5))
    }

    @Test("with no map to be had, the trail is drawn on the hike's colour where a map would have it")
    func posterDrawsTheTrail() async throws {
        // One line down the middle of the unit square, top to bottom.
        let shape = WalkShareRouteShape(trail: [[CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)]], walked: [])
        let request = WalkShareMapRequest(track: .empty, shape: shape, format: .story, tint: .systemGreen)

        let poster = await WalkShareMap.poster(request)
        let image = try #require(poster.cgImage)
        let size = WalkShareMap.pointSize(for: .story)
        let frame = WalkShareMap.trailFrame(on: size)
        let scale = CGFloat(image.width) / size.width

        #expect(poster.size == size)
        #expect(CGFloat(image.width) >= WalkShareFormat.pixelWidth, "as sharp as the picture that is sent")
        let onLine = try #require(WalkShareFixture.pixel(
            in: image,
            at: CGPoint(x: frame.midX * scale, y: frame.midY * scale)
        ))
        let ground = try #require(WalkShareFixture.pixel(in: image, at: CGPoint(x: 20 * scale, y: frame.midY * scale)))
        #expect(onLine.red > 240 && onLine.green > 240 && onLine.blue > 240, "a white line: \(onLine)")
        #expect(ground.green > ground.red + 20 && ground.green < 200, "on the hike's green, darkened: \(ground)")
    }

    @Test("the part of the trail that was not walked recedes, and its casing with it")
    func unwalkedPartRecedes() async throws {
        // Walked down to the middle, and no further.
        let shape = WalkShareRouteShape(
            trail: [[CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)]],
            walked: [[CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 0.5)]]
        )
        let request = WalkShareMapRequest(track: .empty, shape: shape, format: .story, tint: .systemGreen)
        let image = try #require(await WalkShareMap.poster(request).cgImage)
        let size = WalkShareMap.pointSize(for: .story)
        let frame = WalkShareMap.trailFrame(on: size)
        let scale = CGFloat(image.width) / size.width
        let quarter = min(frame.width, frame.height) / 4
        let figures = WalkShareTrailLine.map

        // How light the card is at `x`, as a share of the ground in that row.
        func lightness(x: CGFloat, y: CGFloat) throws -> CGFloat {
            let pixel = try #require(WalkShareFixture.pixel(in: image, at: CGPoint(x: x * scale, y: y * scale)))
            let ground = try #require(WalkShareFixture.pixel(in: image, at: CGPoint(x: 20 * scale, y: y * scale)))
            return CGFloat(pixel.green) / CGFloat(ground.green)
        }
        // How dark the casing of a line of `width` is towards its outer edge:
        // a walked line's inner one lies over the faint line's.
        func casing(of width: CGFloat, y: CGFloat) throws -> CGFloat {
            1 - (try lightness(x: frame.midX + width / 2 + figures.casingWidth * 0.75, y: y))
        }
        let walkedRow = frame.midY - quarter
        let unwalkedRow = frame.midY + quarter
        let walked = try casing(of: WalkShareTrailLine.lineWidth, y: walkedRow)
        let unwalked = try casing(of: WalkShareTrailLine.lineWidth * figures.faintWidthShare, y: unwalkedRow)

        #expect(walked > 0.2, "a dark casing: \(walked)")
        #expect(
            unwalked.isApproximatelyEqual(to: walked * figures.faintOpacity, absoluteTolerance: 0.02),
            "as faint as the line in it: \(unwalked) beside \(walked)"
        )
        #expect(try lightness(x: frame.midX, y: unwalkedRow) < lightness(x: frame.midX, y: walkedRow))
    }

    @Test("a colour is shaded towards black, never past it")
    func shading() {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let orange = UIColor(cgColor: CGColor(srgbRed: 0.8, green: 0.4, blue: 0.2, alpha: 1))
        WalkShareMap.shaded(orange, by: 0.5).getRed(&red, green: &green, blue: &blue, alpha: &alpha)

        #expect(red.isApproximatelyEqual(to: 0.4, absoluteTolerance: 1e-6))
        #expect(green.isApproximatelyEqual(to: 0.2, absoluteTolerance: 1e-6))
        #expect(blue.isApproximatelyEqual(to: 0.1, absoluteTolerance: 1e-6))
        #expect(alpha == 1)
    }

    @Test("a test launch asks for no map")
    func noMapUnderTest() {
        #expect(WalkShareMap.forThisLaunch() == nil)
    }
}
