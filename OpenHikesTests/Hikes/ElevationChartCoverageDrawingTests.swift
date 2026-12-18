//
//  ElevationChartCoverageDrawingTests.swift
//  OpenHikesTests
//
//  What a walk's graph must still say where its colours cannot: on a hike
//  drawn in the gray a left-out stretch is drawn in, and on a trail whose
//  last points carry no height.
//
//  `ElevationChartCoverageTests` holds the bands to the walk's stretches;
//  this draws the graph and looks, as `ElevationChartShadeRenderingTests`
//  does for the map's colours.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

@MainActor
@Suite("Elevation chart coverage drawing")
struct ElevationChartCoverageDrawingTests {
    private static let size = CGSize(width: 320, height: 160)
    /// How far a drawn edge may stand from where the axis puts it, in
    /// points.
    private static let tolerance = 4.0
    /// The least a pixel's red must stand over its green to be the hike's
    /// red, of 255.
    private static let contrast = 24
    /// The least a pixel's alpha must be to be part of the fill, of 255.
    private static let drawn = 10

    /// A walk north, a kilometre and a bit between points.
    private static func route(heights: [Double?]) -> [RouteCoordinate] {
        heights.enumerated().map { index, height in
            RouteCoordinate(latitude: 47.6 + Double(index) * 0.01, longitude: 12.9, elevation: height)
        }
    }

    private static func plot(
        _ profile: RouteProfile,
        tint: Color,
        hiked: ClosedRange<Double>
    ) -> ElevationChartPlot {
        ElevationChartPlot(
            profile: profile,
            tint: tint,
            shades: [],
            coverage: ElevationChartCoverage(ranges: [hiked]),
            domain: ElevationChartView.elevationDomain(profile),
            tracker: TrackerState(),
            onScrub: { _ in /* no-op */ },
            onScrubbingChanged: { _ in /* no-op */ }
        )
    }

    @Test("a hike drawn in gray still tells its hiked stretches from the rest")
    func aGrayHikeStillShowsWhatWasHiked() throws {
        let profile = RouteProfile(route: Self.route(heights: [600, 700, 800, 900, 800, 700, 600, 700, 800]))
        let length = try #require(profile.samples.last?.distanceMeters)
        // The gray a left-out stretch is drawn in, which *Route Style* offers.
        let picture = try Picture(of: Self.plot(profile, tint: .gray, hiked: 0...(length / 2)), size: Self.size)

        let row = try #require(picture.fillRow(drawnFrom: Self.drawn), "the fill should be drawn")
        let alphas = picture.alphas(inRow: row)
        let start = try #require(alphas.firstIndex { $0 >= Self.drawn })
        let end = try #require(alphas.lastIndex { $0 >= Self.drawn })
        let width = end - start
        let hiked = Picture.median(alphas[(start + width * 3 / 20)...(start + width * 7 / 20)])
        let leftOut = Picture.median(alphas[(start + width * 13 / 20)...(start + width * 17 / 20)])
        #expect(hiked - leftOut >= 15, "the hiked fill is \(hiked) of 255 and the left-out one \(leftOut)")
    }

    @Test("a trail whose last points carry no height keeps their room on a walk's graph")
    func aWalksGraphReachesTheEndOfTheRoute() throws {
        let profile = RouteProfile(route: Self.route(heights: [600, 700, 800, 700, 600, nil, nil, nil, nil]))
        let heights = try #require(profile.samples.last?.distanceMeters)
        let length = profile.totalDistanceMeters
        #expect(heights < length * 0.6, "precondition: the heights end half-way along the route")

        #expect(ElevationChartPlot.distanceDomain(of: profile).upperBound == heights)
        #expect(ElevationChartPlot.distanceDomain(of: profile, reachingRouteEnd: true).upperBound == length)

        // A walk over the half that has heights: every height is hiked, and
        // they are half of the trail, so half of the graph.
        let picture = try Picture(of: Self.plot(profile, tint: .red, hiked: 0...heights), size: Self.size)
        let row = try #require(picture.reddestRow(contrast: Self.contrast), "the hiked stretch should be drawn in red")
        let reds = picture.reds(inRow: row, contrast: Self.contrast)
        let start = try #require(reds.firstIndex(of: true))
        let end = try #require(reds.lastIndex(of: true))
        // The plot is narrower than the picture by its y-axis labels, so
        // half of it is less than half of the picture and more than a third.
        let width = Double(end - start)
        #expect(width > Double(Self.size.width) / 3, "red is \(Int(width)) points wide")
        #expect(width < Double(Self.size.width) / 2 + Self.tolerance, "red is \(Int(width)) points wide")
    }
}

/// A drawn view's pixels.
@MainActor
private struct Picture {
    let width: Int
    let height: Int
    private let pixels: [UInt8]

    init(of view: some View, size: CGSize) throws {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        let image = try #require(renderer.cgImage, "the plot should render")
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(
            CGContext(
                data: &bytes,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        width = image.width
        height = image.height
        pixels = bytes
    }

    func alphas(inRow row: Int) -> [Int] {
        (0..<width).map { Int(pixels[(row * width + $0) * 4 + 3]) }
    }

    func reds(inRow row: Int, contrast: Int) -> [Bool] {
        (0..<width).map { column in
            let offset = (row * width + column) * 4
            return Int(pixels[offset]) - Int(pixels[offset + 1]) >= contrast
        }
    }

    /// A row through the fill under the profile, a little over its foot:
    /// the lowest row most of which is drawn is the fill's last, the axis
    /// labels under it being mostly paper, and the profile stands well over
    /// that everywhere.
    func fillRow(drawnFrom threshold: Int) -> Int? {
        let foot = (0..<height).last { row in
            alphas(inRow: row).count { $0 >= threshold } > width / 2
        }
        return foot.map { $0 - 6 }.flatMap { $0 >= 0 ? $0 : nil }
    }

    /// The row with the most of the hike's red in it.
    func reddestRow(contrast: Int) -> Int? {
        let counts = (0..<height).map { row in reds(inRow: row, contrast: contrast).count { $0 } }
        guard let most = counts.max(), most > 0 else { return nil }
        return counts.firstIndex(of: most)
    }

    static func median(_ values: ArraySlice<Int>) -> Int {
        values.sorted()[values.count / 2]
    }
}
