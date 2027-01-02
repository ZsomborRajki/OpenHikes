//
//  JunctionAnnouncerTests.swift
//  OpenHikesSharedTests
//
//  When the phone speaks and the watch taps about a junction. Both devices
//  ask ``JunctionAnnouncer``, and neither can be listened to by a suite, so
//  the whole rule is held here.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Junction announcer")
struct JunctionAnnouncerTests {
    private static let fork = TrailJunction(distanceMeters: 1000, towardsEnd: .keepLeft, towardsStart: .turnRight)

    /// Walks `announcer` from `start` to `end`, a metre at a time unless told, and collects
    /// every cue, with where it was said.
    private static func walk(
        _ announcer: inout JunctionAnnouncer,
        from start: Double,
        to end: Double,
        every meters: Double = 1
    ) -> [(at: Double, cue: JunctionCue)] {
        let step = end >= start ? meters : -meters
        return stride(from: start, through: end, by: step).compactMap { distance in
            announcer.advance(to: distance, isOnTrail: true).map { (distance, $0) }
        }
    }

    @Test("a hiker walking up to a junction hears its distance, then what to do there, once each")
    func twoCuesOnce() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork])

        let cues = Self.walk(&announcer, from: 800, to: 1050)

        #expect(cues.count == 2)
        #expect(cues.first?.cue.maneuver == .keepLeft)
        #expect(cues.first?.cue.metersAhead == 150)
        #expect(cues.first?.at == 850)
        #expect(cues.last?.cue == JunctionCue(junctionIndex: 0, maneuver: .keepLeft, metersAhead: nil))
        #expect(cues.last?.at == 970)
    }

    @Test("nothing is said until the matches say which way the hiker is going")
    func silentUntilDirectionIsKnown() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork])

        #expect(announcer.advance(to: 900, isOnTrail: true) == nil)
        #expect(announcer.advance(to: 905, isOnTrail: true) == nil)
        #expect(announcer.direction == nil)
        let cue = announcer.advance(to: 910, isOnTrail: true)

        #expect(announcer.direction == .towardsEnd)
        #expect(cue?.metersAhead == 90)
    }

    @Test("a direction the caller already knows is used from the first fix")
    func seededDirectionSpeaksAtOnce() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork], direction: .towardsEnd)

        #expect(announcer.advance(to: 880, isOnTrail: true)?.metersAhead == 120)
    }

    @Test("a hiker first placed close to the junction hears only what to do there")
    func lateFirstFixSkipsTheDistance() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork], direction: .towardsEnd)

        let cues = Self.walk(&announcer, from: 950, to: 1010)

        #expect(cues.map(\.cue.metersAhead) == [nil])
        #expect(cues.first?.at == 970)
    }

    @Test("walking the line backwards measures back and says the other direction's advice")
    func reverseDirection() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork])

        let cues = Self.walk(&announcer, from: 1200, to: 950)

        #expect(cues.map(\.cue.maneuver) == [.turnRight, .turnRight])
        #expect(cues.first?.at == 1150)
        #expect(cues.first?.cue.metersAhead == 150)
        #expect(cues.last?.at == 1030)
    }

    @Test("a junction with nothing to say walking this way is passed over for the next")
    func silentJunctionIsSkipped() {
        let straightOn = TrailJunction(distanceMeters: 950, towardsEnd: nil, towardsStart: .keepRight)
        var announcer = JunctionAnnouncer(junctions: [straightOn, Self.fork], direction: .towardsEnd)

        let cues = Self.walk(&announcer, from: 800, to: 1050)

        #expect(cues.map(\.cue.junctionIndex) == [1, 1])
    }

    @Test("a fix off the trail says nothing and does not move the direction")
    func offTrailIsSilent() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork])
        _ = announcer.advance(to: 880, isOnTrail: true)

        #expect(announcer.advance(to: 990, isOnTrail: false) == nil)
        #expect(announcer.direction == nil)
    }

    @Test("GPS wandering around one spot at a fork does not turn the hiker round")
    func jitterKeepsTheDirection() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork], direction: .towardsEnd)
        _ = Self.walk(&announcer, from: 950, to: 975)

        for distance in [972.0, 968, 974, 966, 971] {
            #expect(announcer.advance(to: distance, isOnTrail: true) == nil)
        }
        #expect(announcer.direction == .towardsEnd)
    }

    @Test("a hiker who turns back past the junction hears the other way's advice")
    func turningBackHearsTheReturn() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork], direction: .towardsEnd)
        _ = Self.walk(&announcer, from: 800, to: 1200)

        let cues = Self.walk(&announcer, from: 1200, to: 950)

        // Turned round at 1169, thirty metres back on two fixes in a row.
        #expect(announcer.direction == .towardsStart)
        #expect(cues.map(\.cue.maneuver) == [.turnRight, .turnRight])
        #expect(cues.first?.at == 1150)
        #expect(cues.first?.cue.metersAhead == 150)
        #expect(cues.last?.at == 1030)
    }

    @Test("one stray fix behind the hiker does not turn them round at a fork")
    func strayFixKeepsTheDirection() {
        // A turn behind the hiker, whose way back is a left.
        let behind = TrailJunction(distanceMeters: 890, towardsEnd: nil, towardsStart: .turnLeft)
        var announcer = JunctionAnnouncer(junctions: [behind, Self.fork], direction: .towardsEnd)
        _ = Self.walk(&announcer, from: 800, to: 990)

        // Standing short of the fork: one fix twelve metres back.
        #expect(announcer.advance(to: 978, isOnTrail: true) == nil)
        #expect(announcer.direction == .towardsEnd)

        // Just past it: one fix twelve metres back again, then on.
        _ = Self.walk(&announcer, from: 991, to: 1004)
        #expect(announcer.advance(to: 992, isOnTrail: true) == nil)
        #expect(Self.walk(&announcer, from: 1005, to: 1050).isEmpty)
        #expect(announcer.direction == .towardsEnd)
    }

    @Test("a hiker setting off backwards round a loop is not told of the junction behind them")
    func backwardsFromALoopsStart() {
        let behind = TrailJunction(distanceMeters: 3935, towardsEnd: .turnLeft, towardsStart: .turnRight)
        let next = TrailJunction(distanceMeters: 3695, towardsEnd: .turnLeft, towardsStart: .turnRight)
        var announcer = JunctionAnnouncer(junctions: [behind, next])
        #expect(announcer.advance(to: 0, isOnTrail: true) == nil)

        let cues = Self.walk(&announcer, from: 3890, to: 3650, every: 10)

        #expect(announcer.direction == .towardsStart)
        #expect(cues.map(\.cue.junctionIndex) == [0, 0])
        #expect(cues.map(\.cue.maneuver) == [.turnRight, .turnRight])
    }

    @Test("a hiker passing a loop's start keeps their direction", arguments: [
        (direction: RouteTravelDirection.towardsEnd, from: 3995.0, start: 90.0, end: 200.0),
        (direction: .towardsStart, from: 5, start: 3910, end: 3800),
    ])
    func pastALoopsStart(direction: RouteTravelDirection, from: Double, start: Double, end: Double) {
        let junctions = [110.0, 3890].map { meters in
            TrailJunction(distanceMeters: meters, towardsEnd: .turnLeft, towardsStart: .turnRight)
        }
        var announcer = JunctionAnnouncer(junctions: junctions, direction: direction)
        _ = announcer.advance(to: from, isOnTrail: true)

        let cues = Self.walk(&announcer, from: start, to: end)

        #expect(announcer.direction == direction)
        #expect(cues.map(\.cue.maneuver) == [direction == .towardsEnd ? .turnLeft : .turnRight])
    }

    @Test("a hiker who joins the trail again further back keeps their direction")
    func rejoinedFurtherBack() {
        let behind = TrailJunction(distanceMeters: 480, towardsEnd: .turnLeft, towardsStart: .turnRight)
        var announcer = JunctionAnnouncer(junctions: [behind])
        _ = Self.walk(&announcer, from: 400, to: 800)
        #expect(announcer.advance(to: 700, isOnTrail: false) == nil)

        #expect(Self.walk(&announcer, from: 500, to: 560).isEmpty)
        #expect(announcer.direction == .towardsEnd)
    }

    @Test("a hiker who joins the trail again further back and walks on back is turned round")
    func rejoinedAndTurnedRound() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork], direction: .towardsEnd)
        _ = Self.walk(&announcer, from: 1300, to: 1400)

        let cues = Self.walk(&announcer, from: 1200, to: 950)

        #expect(announcer.direction == .towardsStart)
        #expect(cues.map(\.at) == [1150, 1030])
        #expect(cues.map(\.cue.maneuver) == [.turnRight, .turnRight])
    }

    @Test("a list read again just before a jump still takes it for one")
    func replacedListKeepsTheLastMatch() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork])
        _ = announcer.advance(to: 0, isOnTrail: true)

        announcer = announcer.replacingJunctions(with: [Self.fork])
        _ = announcer.advance(to: 3895, isOnTrail: true)

        #expect(announcer.direction == nil)
    }

    @Test("a second pass, once the hiker has been well away, is said again")
    func laterPassIsSaidAgain() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork], direction: .towardsEnd)
        _ = Self.walk(&announcer, from: 800, to: 1300)
        _ = Self.walk(&announcer, from: 1300, to: 700)

        let cues = Self.walk(&announcer, from: 700, to: 1050)

        #expect(cues.count == 2)
    }

    @Test("two junctions close together are said in the order the hiker meets them")
    func closeJunctionsInOrder() {
        let turn = TrailJunction(distanceMeters: 1025, towardsEnd: .turnRight, towardsStart: .turnLeft)
        var announcer = JunctionAnnouncer(junctions: [turn, Self.fork], direction: .towardsEnd)

        let cues = Self.walk(&announcer, from: 800, to: 1050)

        #expect(cues.map(\.cue.maneuver) == [.keepLeft, .keepLeft, .turnRight])
        #expect(cues.map { $0.cue.metersAhead == nil } == [false, true, true])
        // The turn after the fork is said at the fork, not before it, where
        // the hiker would take it at the fork.
        #expect(cues.map(\.at) == [850, 970, 1000])
    }

    @Test("walking back the same way, the next junction still waits for the one being reached")
    func closeJunctionsInOrderBackwards() {
        let turn = TrailJunction(distanceMeters: 975, towardsEnd: .turnRight, towardsStart: .turnLeft)
        var announcer = JunctionAnnouncer(junctions: [turn, Self.fork], direction: .towardsStart)

        let cues = Self.walk(&announcer, from: 1200, to: 950)

        #expect(cues.map(\.cue.maneuver) == [.turnRight, .turnRight, .turnLeft])
        #expect(cues.map(\.cue.junctionIndex) == [1, 1, 0])
        #expect(cues.map(\.at) == [1150, 1030, 1000])
    }

    @Test("a list read again keeps what was said: the turn said is not said again, and still holds the next back")
    func replacedListKeepsWhatWasSaid() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork])
        let before = Self.walk(&announcer, from: 800, to: 985)
        #expect(before.map(\.at) == [850, 970], "precondition: both of the fork's cues are said")
        let turn = TrailJunction(distanceMeters: 1025, towardsEnd: .turnRight, towardsStart: .turnLeft)
        let early = TrailJunction(distanceMeters: 400, towardsEnd: .turnLeft, towardsStart: .turnRight)

        announcer = announcer.replacingJunctions(with: [turn, Self.fork, early])
        let after = Self.walk(&announcer, from: 986, to: 1050)

        #expect(announcer.direction == .towardsEnd)
        #expect(after.map(\.cue) == [JunctionCue(junctionIndex: 2, maneuver: .turnRight, metersAhead: nil)])
        #expect(after.map(\.at) == [1000])
    }

    @Test("a junction read again a few centimetres along is the one already said, and one two metres along another")
    func replacedListMatchesAJunctionALittleOff() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork])
        #expect(Self.walk(&announcer, from: 800, to: 985).count == 2, "precondition: both of the fork's cues are said")
        let moved = { (meters: Double) in
            TrailJunction(distanceMeters: 1000 + meters, towardsEnd: .keepLeft, towardsStart: .turnRight)
        }

        var nearby = announcer.replacingJunctions(with: [moved(0.04)])
        var apart = announcer.replacingJunctions(with: [moved(2)])

        // A node read to six places in one source and seven in another.
        #expect(Self.walk(&nearby, from: 986, to: 1050).isEmpty)
        #expect(Self.walk(&apart, from: 986, to: 1050).map(\.at) == [986])
    }

    @Test("a list read again before a junction's distance is said still says it")
    func replacedListSaysWhatWasNotSaid() {
        var announcer = JunctionAnnouncer(junctions: [], direction: .towardsEnd)
        #expect(Self.walk(&announcer, from: 700, to: 845).isEmpty)

        announcer = announcer.replacingJunctions(with: [Self.fork])
        let cues = Self.walk(&announcer, from: 846, to: 1050)

        // At 850 itself: the direction is not waited for again.
        #expect(cues.map(\.at) == [850, 970])
    }

    @Test("a hiker turning back as the list is read again is turned round as soon as before")
    func replacedListKeepsTheTurnBack() {
        var announcer = JunctionAnnouncer(junctions: [Self.fork], direction: .towardsEnd)
        _ = Self.walk(&announcer, from: 800, to: 1200)
        // One fix thirty-five metres back from the furthest point reached.
        _ = announcer.advance(to: 1165, isOnTrail: true)

        announcer = announcer.replacingJunctions(with: [Self.fork])
        _ = announcer.advance(to: 1160, isOnTrail: true)

        #expect(announcer.direction == .towardsStart)
    }

    @Test("junctions handed in any order are kept by distance")
    func junctionsAreSorted() {
        let early = TrailJunction(distanceMeters: 200, towardsEnd: .turnLeft, towardsStart: nil)
        let announcer = JunctionAnnouncer(junctions: [Self.fork, early])

        #expect(announcer.junctions.map(\.distanceMeters) == [200, 1000])
    }

    @Test("the distance is said to the nearest ten metres, or fifty feet")
    func roundedDistance() {
        let cue = JunctionCue(junctionIndex: 0, maneuver: .keepLeft, metersAhead: 137)
        let metric = Locale(identifier: "de_DE")
        let imperial = Locale(identifier: "en_US")

        #expect(cue.roundedDistance(locale: metric) == Measurement(value: 140, unit: UnitLength.meters))
        #expect(cue.roundedDistance(locale: imperial) == Measurement(value: 450, unit: UnitLength.feet))
        #expect(JunctionCue(junctionIndex: 0, maneuver: .straight, metersAhead: 2)
            .roundedDistance(locale: metric)?.value == 10)
        #expect(JunctionCue(junctionIndex: 0, maneuver: .straight, metersAhead: nil)
            .roundedDistance(locale: metric) == nil)
    }

    @Test("a maneuver's side is the side the trail goes to")
    func maneuverSides() {
        #expect(JunctionManeuver.allCases.filter { $0.side == .left } == [.keepLeft, .sharpLeft, .turnLeft])
        #expect(JunctionManeuver.allCases.filter { $0.side == .right } == [.keepRight, .sharpRight, .turnRight])
        #expect(JunctionManeuver.straight.side == .ahead)
    }
}
