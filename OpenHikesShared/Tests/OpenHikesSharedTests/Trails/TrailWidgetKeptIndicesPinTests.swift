//
//  TrailWidgetKeptIndicesPinTests.swift
//  OpenHikesSharedTests
//
//  Exactly which points the widget's line keeps, for small routes whose
//  answers can be read whole. The bound and the shape at the real budget are
//  `TrailWidgetPauseTests`'.
//

@testable import OpenHikesShared
import Testing

@Suite("Trail widget kept indices, pinned")
struct TrailWidgetKeptIndicesPinTests {
    /// The line of a route whose points lie a degree apart, each where its own
    /// index says, so every pause is as long as the next.
    private static func kept(count: Int, maxPoints: Int = 10, legs: [Int] = [], pauseBudget: Int = 3) -> [Int] {
        SharedTrailSnapshot.line(
            of: Array(0..<count),
            cutAt: TrailRuns(pointCount: count, pauseIndices: legs.map { $0 + 1 }),
            maxPoints: maxPoints,
            pauseBudget: pauseBudget
        ) { SharedTrailSnapshot.CodableCoordinate(latitude: 0, longitude: Double($0)) }
            .polyline
            .map { Int($0.longitude) }
    }

    @Test("an empty route, a single point and a route of exactly the budget are kept whole")
    func shortRoutesAreWhole() {
        #expect(Self.kept(count: 0).isEmpty)
        #expect(Self.kept(count: 1) == [0])
        #expect(Self.kept(count: 10, legs: [3]) == Array(0..<10))
    }

    @Test("a route one past the budget, with no pause, is the plain stride")
    func onePastTheBudget() {
        #expect(Self.kept(count: 11) == [0, 1, 2, 3, 4, 6, 7, 8, 9, 10])
    }

    /// Fifteen points over 62 put one of the stride's positions on a half,
    /// 30.5, which the stride's rounding sends to 30.
    @Test("the stride's rounding of a position that falls on a half")
    func strideOnAHalf() {
        #expect(Self.kept(count: 62, maxPoints: 15) == [0, 4, 9, 13, 17, 22, 26, 30, 35, 39, 44, 48, 52, 57, 61])
    }

    @Test("adjacent pauses share an end, and the stride fills the rest")
    func adjacentPauses() {
        #expect(Self.kept(count: 23, legs: [4, 5]) == [0, 3, 4, 5, 6, 9, 13, 16, 19, 22])
    }

    @Test("a pause past the pause budget is left to the stride")
    func pausePastTheBudget() {
        #expect(Self.kept(count: 40, legs: [10, 20, 30], pauseBudget: 2) == [0, 7, 10, 11, 16, 20, 21, 25, 32, 39])
    }

    /// Four pauses in a row have five ends, which three pauses' budget of
    /// points would pay for.
    @Test("pauses that share an end count one each against the pause budget")
    func adjacentPausesPastTheBudget() {
        #expect(Self.kept(count: 40, legs: [10, 11, 12, 13]) == [0, 7, 10, 11, 12, 13, 18, 25, 32, 39])
    }

    @Test("a pause on the first or last leg shares the route's own end")
    func pausesAtTheEnds() {
        #expect(Self.kept(count: 40, legs: [38]) == [0, 5, 11, 16, 21, 26, 32, 37, 38, 39])
        #expect(Self.kept(count: 30, legs: [0, 28]) == [0, 1, 2, 7, 12, 17, 22, 27, 28, 29])
        #expect(Self.kept(count: 62, maxPoints: 16, legs: [20])
            == [0, 5, 9, 14, 18, 20, 21, 25, 29, 34, 38, 43, 47, 52, 56, 61])
    }
}
