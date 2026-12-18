//
//  ElevationChartCoverageTests.swift
//  OpenHikesTests
//
//  The elevation graph of a trail one walk covered part of: the bands its
//  gradient is built from, and the picture drawn from them.
//
//  The bands are where a wrong answer would draw. A walk's stretches are
//  written in the order they were walked, and one walked there and back is
//  written twice, so stretches out of order or over each other would hand
//  SwiftUI a gradient whose stops run backwards. And a stretch left out has
//  to be drawn in no colour: in the hike's own, the graph would say the
//  whole trail was hiked.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

@MainActor
@Suite("Elevation chart coverage")
struct ElevationChartCoverageTests {
    private typealias Band = ElevationChartShade.Band

    private static func hiked(_ fractions: ClosedRange<Double>) -> Band {
        Band(fractions: fractions, shade: nil)
    }

    private static func leftOut(_ fractions: ClosedRange<Double>) -> Band {
        Band(fractions: fractions, shade: nil, isMuted: true)
    }

    @Test("a walk that stopped part-way is hiked to there and left out from there")
    func aWalkThatStoppedPartWay() {
        let bands = ElevationChartCoverage(ranges: [0...620]).bands(over: 1000)

        #expect(bands == [Self.hiked(0...0.62), Self.leftOut(0.62...1)])
    }

    @Test("what lies between two stretches, before the first and after the last is left out")
    func gapsAreLeftOut() {
        let bands = ElevationChartCoverage(ranges: [100...400, 600...800]).bands(over: 1000)

        #expect(bands == [
            Self.leftOut(0...0.1),
            Self.hiked(0.1...0.4),
            Self.leftOut(0.4...0.6),
            Self.hiked(0.6...0.8),
            Self.leftOut(0.8...1),
        ])
    }

    @Test("a walk that covered the whole trail is one band in the hike's colour")
    func theWholeTrail() {
        #expect(ElevationChartCoverage(ranges: [0...1000]).bands(over: 1000) == [Self.hiked(0...1)])
    }

    /// What a walk says of a trail edited since: its stretches were measured
    /// along another line, so none is drawn along this one.
    @Test("no stretches at all leave the whole profile out")
    func nothingHiked() {
        #expect(ElevationChartCoverage(ranges: []).bands(over: 1000) == [Self.leftOut(0...1)])
    }

    @Test("stretches out of order, over each other and past the end are held to the graph")
    func stretchesAreHeldToTheGraph() {
        let bands = ElevationChartCoverage(ranges: [500...1200, 0...300, 200...400]).bands(over: 1000)

        #expect(bands == [Self.hiked(0...0.4), Self.leftOut(0.4...0.5), Self.hiked(0.5...1)])
        // In order, each starting where the one before it ended: a gradient
        // whose stops ran backwards would be drawn as SwiftUI pleased.
        for (band, next) in zip(bands, bands.dropFirst()) {
            #expect(band.fractions.upperBound == next.fractions.lowerBound)
        }
    }

    @Test("two stretches that meet are one band")
    func meetingStretchesAreOne() {
        #expect(ElevationChartCoverage(ranges: [0...250, 250...500]).bands(over: 1000) == [
            Self.hiked(0...0.5),
            Self.leftOut(0.5...1),
        ])
    }

    @Test("a graph with no width has no bands")
    func noWidthNoBands() {
        #expect(ElevationChartCoverage(ranges: [0...100]).bands(over: 0).isEmpty)
    }

    // MARK: The picture

    private static let size = CGSize(width: 320, height: 160)
    /// How far the drawn change may stand from where the axis puts it, in
    /// points: the antialiased edge of a band and a grid line beside it.
    private static let tolerance = 4.0
    /// The least a pixel's red must stand over its green to be the hike's
    /// colour, of 255: gray over the sheet is neither.
    private static let contrast = 24

    /// A walk north with a height at every point.
    private static let route: [RouteCoordinate] = [600.0, 700, 800, 900, 800, 700, 600, 700, 800]
        .enumerated()
        .map { index, height in
            RouteCoordinate(latitude: 47.6 + Double(index) * 0.01, longitude: 12.9, elevation: height)
        }

    @Test("a point is covered where a stretch holds it, its ends included")
    func aPointIsCoveredWhereAStretchHoldsIt() {
        let coverage = ElevationChartCoverage(ranges: [100...400, 700...900])
        #expect(coverage.covers(100))
        #expect(coverage.covers(250))
        #expect(coverage.covers(900))
        #expect(!coverage.covers(50))
        #expect(!coverage.covers(550))
        #expect(!ElevationChartCoverage(ranges: []).covers(0))
    }

    @Test("a walk's graph says in words whether the point under its tracker was hiked")
    func theSpokenPositionSaysWhetherThePointWasHiked() throws {
        let profile = RouteProfile(route: Self.route)
        let length = try #require(profile.samples.last?.distanceMeters)
        let coverage = ElevationChartCoverage(ranges: [0...(length / 2)])
        let first = try #require(profile.sample(atDistance: 0))
        let last = try #require(profile.sample(atDistance: length))

        let hiked = ElevationChartSpokenPosition.description(of: first, in: profile, coverage: coverage)
        let leftOut = ElevationChartSpokenPosition.description(of: last, in: profile, coverage: coverage)
        #expect(hiked.hasSuffix(", Hiked"), "spoken as \(hiked)")
        #expect(leftOut.hasSuffix(", Not hiked"), "spoken as \(leftOut)")
        // The same point on the hike's own graph, which has no walk to say
        // it of.
        let plain = ElevationChartSpokenPosition.description(of: first, in: profile)
        #expect(hiked == "\(plain), Hiked")
    }

    @Test("the hiked half of a profile is drawn in the hike's colour and the rest in none")
    func theHikedHalfIsDrawnInTheHikesColor() throws {
        let profile = RouteProfile(route: Self.route)
        let length = try #require(profile.samples.last?.distanceMeters)
        let plot = ElevationChartPlot(
            profile: profile,
            tint: .red,
            // The map's colours, which a walk's coverage takes the place of.
            shades: [ElevationChartShade(meters: 0...length, shade: .easiest)],
            coverage: ElevationChartCoverage(ranges: [0...(length / 2)]),
            domain: ElevationChartView.elevationDomain(profile),
            tracker: TrackerState(),
            onScrub: { _ in /* no-op */ },
            onScrubbingChanged: { _ in /* no-op */ }
        )

        let row = try Self.fillRow(of: plot)
        let start = try #require(row.firstIndex(of: true), "the hiked stretch should be drawn in red")
        let end = try #require(row.lastIndex(of: true))
        // The fill is as wide as the plot, which is narrower than the picture
        // by its y-axis labels: the hiked half is half of the plot, so it is
        // less than half of the picture and more than a third.
        #expect(Double(start) <= Self.tolerance * 3, "the profile starts hiked, and red starts at \(start)")
        let width = Double(end - start)
        #expect(width > Double(Self.size.width) / 3, "red is \(Int(width)) points wide")
        #expect(width < Double(Self.size.width) / 2 + Self.tolerance, "red is \(Int(width)) points wide")
    }

    /// One row of the picture, through the fill under the profile, as
    /// whether each pixel is the hike's red: the row with the most of it.
    private static func fillRow(of plot: some View) throws -> [Bool] {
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
            (0..<width).map { x -> Bool in
                let offset = (y * width + x) * 4
                return Int(pixels[offset]) - Int(pixels[offset + 1]) >= contrast
            }
        }
        let fullest = rows.max { first, second in
            first.count { $0 } < second.count { $0 }
        }
        return try #require(fullest)
    }
}
