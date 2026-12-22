//
//  TrailLegMemoTests.swift
//  OpenHikesTests
//
//  What the drawing remembers about its own legs.
//
//  Two rules, and both of them are invisible from the screen until they are
//  wrong. **Only settled answers are kept** — a refusal that were remembered
//  would make *Try Again* answer instantly with the failure it was asked to
//  retry — and **the memo is bounded**, or a long editing session is a drawing
//  that grows in memory for as long as it is open.
//
//  ``TrailDraftRoutingTests`` asserts what this is for, from the draft's side.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Trail leg memo")
struct TrailLegMemoTests {
    private static func ends(_ latitude: Double) -> TrailLegEnds {
        TrailLegEnds(
            start: RouteCoordinate(latitude: latitude, longitude: 12.83),
            end: RouteCoordinate(latitude: latitude + 0.001, longitude: 12.83)
        )
    }

    private static func leg(_ latitude: Double, _ snap: TrailLegSnap) -> TrailLeg {
        let ends = ends(latitude)
        return TrailLeg(
            id: UUID(),
            ends: ends,
            coordinates: ends.straightCoordinates,
            distanceMeters: ends.straightDistanceMeters,
            snap: snap
        )
    }

    @Test("a settled leg is remembered and comes back retargeted")
    func remembersASettledLeg() throws {
        var memo = TrailLegMemo()
        let leg = Self.leg(47.71, .snapped)
        memo.remember(leg)

        let arriving = UUID()
        let recalled = try #require(memo.leg(leg.ends, arrivingAt: arriving))

        #expect(recalled.snap == .snapped)
        #expect(recalled.coordinates == leg.coordinates)
        // The one thing about a remembered leg that is no longer true: which
        // waypoint it arrives at is a fact about the list it is in now.
        #expect(recalled.id == arriving)
    }

    @Test("an answer that there is nothing to follow is remembered too")
    func remembersAGap() {
        var memo = TrailLegMemo()
        let leg = Self.leg(47.71, .unmapped(.noPathBetween))
        memo.remember(leg)

        #expect(memo.leg(leg.ends, arrivingAt: UUID())?.snap == .unmapped(.noPathBetween))
    }

    /// The rule that keeps *Try Again* working: a refusal is a failure rather
    /// than an answer, and remembering it would hand the same failure straight
    /// back to the hiker who asked for another go.
    @Test("a refusal is not remembered")
    func doesNotRememberARefusal() {
        var memo = TrailLegMemo()
        let leg = Self.leg(47.71, .refused(.busy))
        memo.remember(leg)

        #expect(memo.leg(leg.ends, arrivingAt: UUID()) == nil)
    }

    @Test("a leg nobody has asked about is not remembered")
    func doesNotRememberTheUnasked() {
        var memo = TrailLegMemo()
        let unasked = [Self.leg(47.71, .freehand), Self.leg(47.72, .routing)]
        memo.remember(unasked)

        #expect(unasked.allSatisfy { memo.leg($0.ends, arrivingAt: UUID()) == nil })
    }

    @Test("remembering the same leg twice keeps one slot")
    func rememberingTwiceKeepsOneSlot() {
        var memo = TrailLegMemo()
        let later = Self.leg(47.71, .unmapped(.noPathBetween))
        memo.remember(Self.leg(47.71, .snapped))
        memo.remember(later)

        var once = TrailLegMemo()
        once.remember(later)
        #expect(memo == once)
        #expect(
            memo.leg(Self.ends(47.71), arrivingAt: UUID())?.snap == .unmapped(.noPathBetween),
            "the later answer is the one that stands"
        )
    }

    /// Oldest first, so a drawing that has been rearranged for a long time
    /// stops growing rather than keeping every adjacency it ever had.
    @Test("the memo is bounded, and drops the oldest")
    func theMemoIsBounded() {
        var memo = TrailLegMemo()
        let first = Self.leg(47.0, .snapped)
        memo.remember(first)
        let later = (1...TrailLegMemo.capacity).map { Self.leg(47.0 + Double($0) / 100, .snapped) }
        memo.remember(later)

        #expect(later.allSatisfy { memo.leg($0.ends, arrivingAt: UUID()) != nil }, "as many as there is room for")
        #expect(memo.leg(first.ends, arrivingAt: UUID()) == nil)
    }

    /// The routers' own caches, which live as long as the app does: one per
    /// travel mode, so an unbounded one grows with every leg ever asked.
    @Test("a router's answers are bounded the same way, oldest first")
    func theAnswerCacheIsBounded() {
        var cache = TrailLegAnswerCache<TrailLegRoute>()
        let first = Self.ends(47.0)
        cache.store(.straight(along: first, .snapped), for: first)
        let later = (1...TrailLegMemo.capacity).map { Self.ends(47.0 + Double($0) / 100) }
        cache.store(.straight(along: later[0], .snapped), for: later[0])
        // Answered again once another has been: in a second slot, it would
        // push that other one out below.
        cache.store(.straight(along: first, .unmapped(.noPathBetween)), for: first)
        #expect(cache[first]?.snap == .unmapped(.noPathBetween))

        for ends in later.dropFirst() {
            cache.store(.straight(along: ends, .snapped), for: ends)
        }

        #expect(cache[first] == nil)
        #expect(later.allSatisfy { cache[$0] != nil }, "as many as there is room for, in one slot each")
    }
}
