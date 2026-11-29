//
//  ElevationChartShadeRenderingTests.swift
//  OpenHikesTests
//
//  Where a colour changes on the drawn graph. `ElevationChartShadeTests`
//  holds the bands to the route's length; this holds the picture to the
//  bands, which nothing short of drawing it can.
//
//  Swift Charts lays a gradient across the bounds of the marks it styles,
//  and the bands are shares of the graph's x-axis. The two are the same span
//  only while the profile starts at the start of the axis. A track whose
//  first points carry no height starts part-way along it, and there every
//  colour was drawn too far along: with the profile starting a quarter of
//  the way in, a change at the half-way point was drawn at five eighths. The
//  marks' styles are aligned with the plot area for that
//  (`alignsMarkStylesWithPlotArea`), and this draws such a track and looks.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

@MainActor
@Suite("Elevation chart shade rendering")
struct ElevationChartShadeRenderingTests {
    private static let size = CGSize(width: 320, height: 160)
    /// How far the drawn change may stand from where the axis puts it, in
    /// points: the antialiased edge of a band and a grid line beside it.
    private static let tolerance = 4.0
    /// The least a pixel's red and green must differ by to be called one or
    /// the other, of 255: a grid line over the fill is neither.
    private static let contrast = 12

    /// A walk north, a kilometre and a bit between points, whose first two
    /// points carry no height: the profile starts a quarter of the way along
    /// its own axis.
    private static let route: [RouteCoordinate] = [nil, nil, 600.0, 700, 800, 900, 800, 700, 600]
        .enumerated()
        .map { index, height in
            RouteCoordinate(latitude: 47.6 + Double(index) * 0.01, longitude: 12.9, elevation: height)
        }

    @Test("a profile that starts part-way along its axis changes colour where the route does")
    func aChangeOfColorStandsWhereTheAxisPutsIt() throws {
        let profile = RouteProfile(route: Self.route)
        let first = try #require(profile.samples.first?.distanceMeters)
        let last = try #require(profile.samples.last?.distanceMeters)
        #expect(first > last / 5, "precondition: the profile starts well along its axis")
        // Green to the half-way point of the axis, red from there.
        let change = last / 2
        let plot = ElevationChartPlot(
            profile: profile,
            tint: .blue,
            shades: [
                ElevationChartShade(meters: 0...change, shade: .easiest),
                ElevationChartShade(meters: change...last, shade: .hard),
            ],
            domain: ElevationChartView.elevationDomain(profile),
            tracker: TrackerState(),
            onScrub: { _ in /* no-op */ },
            onScrubbingChanged: { _ in /* no-op */ }
        )

        let row = try Self.fillRow(of: plot)
        let start = try #require(row.firstIndex { $0 != .neither }, "the fill should be drawn")
        let end = try #require(row.lastIndex { $0 != .neither })
        let drawn = try #require(row.firstIndex(of: .red), "the second colour should be drawn")
        #expect(row[start] == .green, "the profile starts in the first colour")

        // The fill runs from the first height to the last, so its ends say
        // where two distances stand, and the change is placed between them.
        let expected = Double(start) + (change - first) / (last - first) * Double(end - start)
        #expect(
            abs(Double(drawn) - expected) <= Self.tolerance,
            "drawn at \(drawn), and the axis puts \(Int(change)) m at \(Int(expected.rounded()))"
        )
    }

    private enum Tone { case green, red, neither }

    /// One row of the picture, through the fill under the profile: the row
    /// of the plot with the most colour in it, which is the one just over
    /// the baseline, where the fill is as wide as the profile is long.
    private static func fillRow(of plot: some View) throws -> [Tone] {
        let renderer = ImageRenderer(content: plot.frame(width: size.width, height: size.height))
        renderer.scale = 1
        let image = try #require(renderer.cgImage, "the plot should render")
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(
            CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let rows = (0..<height).map { y in
            (0..<width).map { x -> Tone in
                let offset = (y * width + x) * 4
                let red = Int(pixels[offset])
                let green = Int(pixels[offset + 1])
                if red - green >= contrast { return .red }
                if green - red >= contrast { return .green }
                return .neither
            }
        }
        let fullest = rows.max { first, second in
            first.count { $0 != .neither } < second.count { $0 != .neither }
        }
        return try #require(fullest)
    }
}
