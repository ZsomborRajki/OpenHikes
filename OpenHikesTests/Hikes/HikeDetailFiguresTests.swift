//
//  HikeDetailFiguresTests.swift
//  OpenHikesTests
//
//  Where the hike's own screen draws each of its figures. They were one list
//  cut in two, and are sorted by name now: three in the strip beside the
//  graph, a handful two to a row under *Statistics*, two in *About*, the
//  highest and the lowest on the graph's readout, and the first and the last
//  moment as the hours under the hike's name.
//
//  The list every other screen draws is held here too: the same figures, in
//  the order they always had.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Hike detail figures")
struct HikeDetailFiguresTests {
    private static let start = Date(timeIntervalSince1970: 1_757_000_000)
    private static let distanceMeters = 8000.0

    /// A fix an hour and two kilometres apart, up and over: a clock to divide
    /// by and heights to climb, so every figure is drawn.
    private static func route(clocked: Bool = true, heights: Bool = true) -> [RouteCoordinate] {
        [800.0, 1300, 1800, 1600].enumerated().map { index, elevation in
            RouteCoordinate(
                latitude: 47.60 + Double(index) * 0.02,
                longitude: 12.90,
                elevation: heights ? elevation : nil,
                timestamp: clocked ? start.addingTimeInterval(Double(index) * 3600) : nil
            )
        }
    }

    private func figures(clocked: Bool = true, heights: Bool = true) async throws -> HikeDetailFigures {
        try await HikeDetailPreparation.prepare(
            route: Self.route(clocked: clocked, heights: heights),
            distanceMeters: Self.distanceMeters
        ).figures
    }

    @Test("the strip beside the graph is the distance, the time and the climb, in that order")
    func theStripSaysHowBigTheHikeIs() async throws {
        let figures = try await figures()

        let allHeadline = figures.headline.allSatisfy(\.isHeadline)
        #expect(figures.headline.map(\.label) == ["Distance", "Duration", "Elevation Gain"])
        #expect(allHeadline)
    }

    @Test("Statistics holds what is drawn nowhere else: the descent and the three speeds")
    func theGridHoldsWhatIsLeft() async throws {
        let figures = try await figures()

        #expect(figures.grid.map(\.label) == ["Elevation Loss", "Overall Avg Speed", "Moving Avg Speed", "Max Speed"])
    }

    @Test("how the line was made closes About, and is there for every line")
    func aboutSaysHowTheLineWasMade() async throws {
        let whole = try await figures().about
        let bare = try await figures(clocked: false, heights: false).about

        #expect(whole.map(\.label) == ["Track Points"])
        #expect(bare.map(\.label) == ["Track Points"])
    }

    @Test("the highest and the lowest point are the graph's, and are in neither card")
    func theExtremesBelongToTheGraph() async throws {
        let figures = try await figures()

        #expect(figures.hasGraph)
        #expect(figures.highest?.label == "Max Elevation")
        #expect(figures.lowest?.label == "Min Elevation")
        let carded = Set((figures.headline + figures.grid + figures.about).map(\.id))
        let extremes = Set([figures.highest, figures.lowest].compactMap(\.self).map(\.id))
        #expect(extremes.count == 2)
        #expect(carded.isDisjoint(with: extremes))
    }

    /// A track can carry a height on one point alone, and one height draws
    /// no graph. It was the *Max Elevation* and the *Min Elevation* row of
    /// the list alike, and with the list gone it had nowhere to be read.
    @Test("one height with no graph to read it on stays among the statistics, as the highest and the lowest")
    func oneHeightStaysAmongTheStatistics() async throws {
        let route = [nil, 1300.0, nil, nil].enumerated().map { index, elevation in
            RouteCoordinate(latitude: 47.60 + Double(index) * 0.02, longitude: 12.90, elevation: elevation)
        }

        let prepared = try await HikeDetailPreparation.prepare(route: route, distanceMeters: Self.distanceMeters)

        #expect(!ElevationChartView.draws(prepared.profile), "precondition: one height is no profile to draw")
        #expect(!prepared.figures.hasGraph)
        #expect(prepared.figures.grid.map(\.label) == ["Max Elevation", "Min Elevation"])
        #expect(prepared.figures.highest?.value == prepared.figures.lowest?.value)
    }

    /// A track with a clock on one point alone, or the same moment on every
    /// point, ran between no hours. It was the *Start* and the *End* row
    /// alike.
    @Test(
        "a line with one moment says the day and that moment",
        arguments: [[0], [0, 1, 2, 3]]
    )
    func aLineWithOneMomentSaysIt(clocked: [Int]) async throws {
        let route = [800.0, 1300, 1800, 1600].enumerated().map { index, elevation in
            RouteCoordinate(
                latitude: 47.60 + Double(index) * 0.02,
                longitude: 12.90,
                elevation: elevation,
                timestamp: clocked.contains(index) ? Self.start : nil
            )
        }

        let figures = try await HikeDetailPreparation.prepare(
            route: route,
            distanceMeters: Self.distanceMeters
        ).figures

        #expect(figures.walked == Self.start...Self.start)
        #expect(figures.walkedText == Self.start.formatted(date: .abbreviated, time: .shortened))
    }

    /// An imported track can run its clock against its points. The rows said
    /// both moments whatever their order, so the line under the name does.
    @Test("a line whose clock runs against its points says the hours all the same")
    func aClockRunningBackwardsStillSaysItsHours() async throws {
        let later = Self.start.addingTimeInterval(3 * 3600)
        let route = [800.0, 1300, 1800, 1600].enumerated().map { index, elevation in
            RouteCoordinate(
                latitude: 47.60 + Double(index) * 0.02,
                longitude: 12.90,
                elevation: elevation,
                timestamp: later.addingTimeInterval(-Double(index) * 3600)
            )
        }

        let figures = try await HikeDetailPreparation.prepare(
            route: route,
            distanceMeters: Self.distanceMeters
        ).figures

        #expect(figures.walked == Self.start...later)
        #expect(figures.walkedText == (Self.start..<later).formatted(date: .abbreviated, time: .shortened))
    }

    /// The hours under the hike's name, in place of two rows that each spelled
    /// the day out again.
    @Test("a clocked line says the hours it ran between, from its first moment to its last")
    func aClockedLineSaysItsHours() async throws {
        let figures = try await figures()
        let end = Self.start.addingTimeInterval(3 * 3600)

        #expect(figures.walked == Self.start...end)
        #expect(figures.walkedText == (Self.start..<end).formatted(date: .abbreviated, time: .shortened))
    }

    @Test("a line with no clock says no hours, and no speed")
    func aLineWithNoClockSaysNoHours() async throws {
        let figures = try await figures(clocked: false)

        #expect(figures.walked == nil)
        #expect(figures.walkedText == nil)
        #expect(figures.grid.map(\.label) == ["Elevation Loss"])
        #expect(figures.headline.map(\.label) == ["Distance", "Estimated Time", "Elevation Gain"])
    }

    @Test("a line with neither clock nor heights has its distance, and nothing under Statistics")
    func aBareLineHasItsDistance() async throws {
        let figures = try await figures(clocked: false, heights: false)

        #expect(figures.headline.map(\.label) == ["Distance"])
        #expect(figures.grid.isEmpty)
        #expect(figures.highest == nil)
    }

    /// The community preview and a walk's summary draw the list.
    @Test("the list every other screen draws is every figure, in the order it always had")
    func theListKeepsItsOrder() async throws {
        let prepared = try await HikeDetailPreparation.prepare(
            route: Self.route(),
            distanceMeters: Self.distanceMeters
        )

        #expect(prepared.stats.map(\.id) == prepared.figures.all.map(\.id))
        #expect(prepared.stats.map(\.label) == [
            "Distance", "Duration", "Elevation Gain", "Elevation Loss", "Max Elevation", "Min Elevation",
            "Overall Avg Speed", "Moving Avg Speed", "Max Speed", "Track Points", "Start", "End",
        ])
    }
}
