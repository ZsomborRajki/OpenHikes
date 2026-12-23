//
//  ElevationChartShadeTests.swift
//  OpenHikesTests
//
//  The elevation graph in the map line's colours: the bands its gradient is
//  built from, and what the graph is handed for the hike the map colours and
//  for any other.
//
//  The bands are where a wrong answer would draw: a stretch measured along
//  another line than the graph's, a gap nobody measured, or two stretches
//  that overlap would otherwise put a colour where the map has none, or hand
//  SwiftUI a gradient whose stops run backwards.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Elevation chart shades")
struct ElevationChartShadeTests {
    private typealias Band = ElevationChartShade.Band

    private func fixtureRoute() throws -> [RouteCoordinate] {
        let url = try #require(
            Bundle.main.url(forResource: UITestTrailTagFixture.gpxName, withExtension: "gpx"),
            "the app bundle should carry the GPX fixture UI tests import"
        )
        return try GPXImport.load(from: url).route
    }

    /// A shading at *Elevation*, which needs no trail graph.
    private func steepnessShading() throws -> RouteShading {
        let defaults = try #require(UserDefaults(suiteName: "ElevationChartShadeTests-\(UUID().uuidString)"))
        defaults.set(RouteColoring.elevation.rawValue, forKey: SettingsKey.routeColoring)
        return RouteShading(provider: nil, defaults: defaults)
    }

    @Test("stretches that meet end to end are bands that meet, each its share of the width")
    func meetingStretchesMeet() {
        let bands = ElevationChartShade.bands(
            of: [
                ElevationChartShade(meters: 0...250, shade: .easiest),
                ElevationChartShade(meters: 250...1000, shade: .hard),
            ],
            over: 1000
        )

        #expect(bands == [
            Band(fractions: 0...0.25, fill: .shade(.easiest)),
            Band(fractions: 0.25...1, fill: .shade(.hard)),
        ])
    }

    /// The map leaves a stretch it could not measure in the line's colour: a
    /// way OpenStreetMap grades nowhere, or points with no height.
    @Test("a stretch nothing was measured along is a band in the hike's own colour")
    func gapsKeepTheHikesColor() {
        let bands = ElevationChartShade.bands(
            of: [
                ElevationChartShade(meters: 100...400, shade: .easy),
                ElevationChartShade(meters: 600...800, shade: .harder),
            ],
            over: 1000
        )

        #expect(bands == [
            Band(fractions: 0...0.1, fill: .tint),
            Band(fractions: 0.1...0.4, fill: .shade(.easy)),
            Band(fractions: 0.4...0.6, fill: .tint),
            Band(fractions: 0.6...0.8, fill: .shade(.harder)),
            Band(fractions: 0.8...1, fill: .tint),
        ])
    }

    /// For a moment after an edit the graph is drawn from one line and the
    /// stretches were measured along another.
    @Test("stretches measured along another line never overlap, and never run past the graph")
    func stretchesAreHeldToTheGraph() {
        let bands = ElevationChartShade.bands(
            of: [
                ElevationChartShade(meters: 0...600, shade: .easy),
                ElevationChartShade(meters: 400...900, shade: .hard),
                ElevationChartShade(meters: 900...1500, shade: .harder),
                ElevationChartShade(meters: 1500...1800, shade: .hardest),
            ],
            over: 1000
        )

        #expect(bands == [
            Band(fractions: 0...0.6, fill: .shade(.easy)),
            Band(fractions: 0.6...0.9, fill: .shade(.hard)),
            Band(fractions: 0.9...1, fill: .shade(.harder)),
        ])
    }

    @Test("with nothing to colour there are no bands, and the graph keeps the hike's colour")
    func nothingToColorIsNoBands() {
        let shade = ElevationChartShade(meters: 0...100, shade: .easy)

        #expect(ElevationChartShade.bands(of: [], over: 1000).isEmpty)
        #expect(ElevationChartShade.bands(of: [shade], over: 0).isEmpty, "a graph with no width")
        #expect(
            ElevationChartShade.bands(of: [ElevationChartShade(meters: 2000...2100, shade: .easy)], over: 1000).isEmpty,
            "a stretch wholly past the end of the graph"
        )
    }

    @Test("the graph is handed the followed hike's stretches, in order, by how far along each runs")
    func theFollowedHikeIsShaded() async throws {
        let route = try fixtureRoute()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, route: route)
        let shading = try steepnessShading()

        shading.follow(hike)
        await shading.measurement?.value

        let shades = shading.chartShades(for: hike.id)
        #expect(!shades.isEmpty, "the fixture GPX should carry heights")
        #expect(shades.map(\.shade) == shading.stretches.map(\.shade))
        let first = try #require(shades.first)
        let last = try #require(shades.last)
        #expect(first.meters.lowerBound >= 0)
        #expect(last.meters.upperBound <= route.lengthMeters + 1)
        for (stretch, next) in zip(shades, shades.dropFirst()) {
            #expect(
                stretch.meters.upperBound <= next.meters.lowerBound,
                "a stretch starts where the last ended, or after"
            )
        }
    }

    /// The map colours the selected hike alone, and a hike's screen can be up
    /// for another.
    @Test("another hike's graph is handed nothing")
    func anotherHikeKeepsItsColor() async throws {
        let context = try Fixture.modelContext()
        let followed = Fixture.hike(in: context, route: try fixtureRoute())
        let other = Fixture.hike(in: context, title: "Another")
        let shading = try steepnessShading()

        shading.follow(followed)
        await shading.measurement?.value

        #expect(!shading.chartShades(for: followed.id).isEmpty)
        #expect(shading.chartShades(for: other.id).isEmpty)
    }

    /// The stretches are measured after the screen opens. The graph asks
    /// before they land, and must be drawn again when they do.
    @Test("a view that asked before the answer landed hears it land")
    func askingHearsTheAnswerLand() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, route: try fixtureRoute())
        let shading = try steepnessShading()
        let asked = ObservationCounter { _ = shading.chartShades(for: hike.id) }

        shading.follow(hike)
        await shading.measurement?.value
        await settleDelegateHop(until: "the graph's question hears the stretches land") { asked.count > 0 }

        #expect(asked.count > 0)
        #expect(!shading.chartShades(for: hike.id).isEmpty)
    }
}
