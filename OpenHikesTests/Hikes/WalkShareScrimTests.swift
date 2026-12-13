//
//  WalkShareScrimTests.swift
//  OpenHikesTests
//
//  Where the darkening under a share card's bare figures falls: from the
//  card's edge for figures near one, to a little past them, and as a band of
//  its own behind figures in the middle of the picture — at its darkest
//  across the whole of the figures.
//

import CoreGraphics
@testable import OpenHikes
import RealModule
import SwiftUI
import Testing

@Suite("Walk share scrim")
struct WalkShareScrimTests {
    private static let canvas = WalkShareFixture.canvas

    @Test("figures near the bottom are darkened from the bottom edge")
    func nearTheBottomComesFromTheBottom() {
        let box = CGRect(x: 18, y: 600, width: 300, height: 100)
        let scrim = WalkShareScrim(under: box, on: Self.canvas)

        #expect(scrim.edge == .bottom)
        #expect(scrim.band.minX == 0 && scrim.band.width == Self.canvas.width)
        #expect(scrim.band.maxY == Self.canvas.height, "it reaches the edge it comes from")
        #expect(scrim.band.minY.isApproximatelyEqual(to: 600 - 100 * WalkShareScrim.feather, absoluteTolerance: 1e-9))
    }

    @Test("figures near the top are darkened from the top edge")
    func nearTheTopComesFromTheTop() {
        let box = CGRect(x: 18, y: 40, width: 300, height: 100)
        let scrim = WalkShareScrim(under: box, on: Self.canvas)

        #expect(scrim.edge == .top)
        #expect(scrim.band.minY == 0)
        #expect(scrim.band.maxY.isApproximatelyEqual(to: 140 + 100 * WalkShareScrim.feather, absoluteTolerance: 1e-9))
    }

    @Test("figures near neither edge get a band of their own, and the rest of the picture is left alone")
    func middleGetsABand() {
        let box = CGRect(x: 18, y: 350, width: 300, height: 100)
        let scrim = WalkShareScrim(under: box, on: Self.canvas)
        let feather = 100 * WalkShareScrim.feather

        #expect(scrim.edge == .middle)
        #expect(scrim.band.minY.isApproximatelyEqual(to: 350 - feather, absoluteTolerance: 1e-9))
        #expect(scrim.band.maxY.isApproximatelyEqual(to: 450 + feather, absoluteTolerance: 1e-9))
        #expect(scrim.band.maxY < Self.canvas.height * 0.75, "the bottom of the photograph is left as it is")
    }

    /// A ramp that ran on through the figures left the name at the top of
    /// them on a fifth of the darkness, grey on a white sky.
    @Test(
        "it is darkest across the whole of the figures, and fades only outside them",
        arguments: [
            CGRect(x: 18, y: 600, width: 300, height: 100),
            CGRect(x: 18, y: 40, width: 300, height: 100),
            CGRect(x: 18, y: 350, width: 300, height: 100),
        ]
    )
    func darkestAcrossTheFigures(box: CGRect) {
        let scrim = WalkShareScrim(under: box, on: Self.canvas)
        let stops = WalkShareScrimLayer.stops(for: scrim)
        let shades = stops.map { Double($0.color.resolve(in: EnvironmentValues()).opacity) }
        let darkest = shades.max() ?? 0
        let top = (box.minY - scrim.band.minY) / scrim.band.height
        let bottom = (box.maxY - scrim.band.minY) / scrim.band.height
        // The darkness at `location`, between the stops either side of it.
        func darkness(at location: CGFloat) -> Double {
            guard let after = stops.firstIndex(where: { $0.location >= location }) else { return shades.last ?? 0 }
            guard after > 0, stops[after].location > stops[after - 1].location else { return shades[after] }
            let along = (location - stops[after - 1].location) / (stops[after].location - stops[after - 1].location)
            return shades[after - 1] + (shades[after] - shades[after - 1]) * Double(along)
        }

        #expect(darkest.isApproximatelyEqual(to: Double(WalkShareScrim.strength), absoluteTolerance: 1e-6))
        for share in stride(from: 0.0, through: 1.0, by: 0.1) {
            let location = top + (bottom - top) * share
            #expect(darkness(at: location).isApproximatelyEqual(to: darkest, absoluteTolerance: 1e-6), "at \(location)")
        }
        let locations = stops.map(\.location)
        #expect(locations == locations.sorted(), "its stops are in order")
        switch scrim.edge {
        case .bottom:
            #expect(shades.first == 0 && shades == shades.sorted(), "darkening downwards to the edge")
        case .top:
            #expect(shades.last == 0 && shades == shades.sorted(by: >), "darkening upwards to the edge")
        case .middle:
            #expect(shades.first == 0 && shades.last == 0, "clear at both ends")
        }
    }

    @Test("it never reaches past the card")
    func staysOnTheCard() {
        for box in [
            CGRect(x: 18, y: 380, width: 300, height: 340),
            CGRect(x: 18, y: 10, width: 300, height: 700),
            CGRect(x: 18, y: 200, width: 300, height: 400),
        ] {
            let scrim = WalkShareScrim(under: box, on: Self.canvas)
            #expect(scrim.band.minY >= 0)
            #expect(scrim.band.maxY <= Self.canvas.height)
        }
    }
}
