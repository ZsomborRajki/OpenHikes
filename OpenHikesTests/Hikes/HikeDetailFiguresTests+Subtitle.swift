//
//  HikeDetailFiguresTests+Subtitle.swift
//  OpenHikesTests
//
//  The line under a hike's name: what kind of line it is, then when it was.
//  The kind is the rule a recording is named by (`RouteShape`), read off the
//  whole line with the rest of the figures, and is left out where the line
//  has no shape to name.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

extension HikeDetailFiguresTests {
    private static let hour: TimeInterval = 3600

    private static func figures(along route: [RouteCoordinate]) async throws -> HikeDetailFigures {
        try await HikeDetailPreparation.prepare(route: route, distanceMeters: 1000).figures
    }

    /// `route` with a fix an hour, from the suite's ``start``.
    private static func clocked(_ route: [RouteCoordinate]) -> [RouteCoordinate] {
        route.enumerated().map { index, point in
            RouteCoordinate(
                latitude: point.latitude,
                longitude: point.longitude,
                elevation: point.elevation,
                timestamp: start.addingTimeInterval(Double(index) * hour)
            )
        }
    }

    @Test("the line under the name says what kind of line it is, then the hours it ran between")
    func theSubtitleLeadsWithTheKindOfLine() async throws {
        let route = Self.clocked(Fixture.ridgeRoute)
        let figures = try await Self.figures(along: route)
        let end = Self.start.addingTimeInterval(Double(route.count - 1) * Self.hour)
        let hours = (Self.start..<end).formatted(date: .abbreviated, time: .shortened)

        #expect(figures.shape == .pointToPoint)
        #expect(HikeDetailFigures.subtitle(figures, onDay: Self.start) == "Point to point · \(hours)")
    }

    @Test("a loop and a walk there and back are each named for what they are")
    func aLoopAndAWalkThereAndBackAreNamed() async throws {
        let loop = try await Self.figures(along: Fixture.loopRoute)
        let thereAndBack = try await Self.figures(along: Fixture.outAndBackRoute)
        let day = Self.start.formatted(date: .abbreviated, time: .omitted)

        #expect(loop.shape == .loop)
        #expect(thereAndBack.shape == .outAndBack)
        // Neither fixture has a clock, so each says the hike's day.
        #expect(HikeDetailFigures.subtitle(loop, onDay: Self.start) == "Loop · \(day)")
        #expect(HikeDetailFigures.subtitle(thereAndBack, onDay: Self.start) == "Out and back · \(day)")
    }

    @Test("until the line is read, the line under the name is the hike's day alone")
    func theSubtitleIsTheDayUntilTheLineIsRead() {
        let day = Self.start.formatted(date: .abbreviated, time: .omitted)

        #expect(HikeDetailFigures.subtitle(nil, onDay: Self.start) == day)
    }

    /// Two fixes a few metres apart never left where they began, so
    /// `RouteShape` has no word for them.
    @Test("a line too slight to have a shape says when it was, with nothing before it")
    func aLineWithNoShapeSaysOnlyWhen() async throws {
        let route = Self.clocked([
            RouteCoordinate(latitude: 47.6, longitude: 12.9, elevation: nil),
            RouteCoordinate(latitude: 47.6001, longitude: 12.9, elevation: nil),
        ])
        let figures = try await Self.figures(along: route)
        let walked = try #require(figures.walkedText)

        #expect(figures.shape == nil)
        #expect(HikeDetailFigures.subtitle(figures, onDay: Self.start) == walked)
    }
}
