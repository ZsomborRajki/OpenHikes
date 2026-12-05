//
//  RouteAssemblyTests.swift
//  OpenHikesDataTests
//
//  A saved recording's line rebuilt from its pieces: the same line while
//  every stretch stands as it was saved, the stretch's other points when its
//  answer changes, and the line there was when it changes back.
//

import CoreLocation
import Foundation
@testable import OpenHikesData
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Route assembly")
struct RouteAssemblyTests {
    private static let start = Date(timeIntervalSince1970: 1_750_000_000)

    /// A point `step` thousandths of a degree north, `east` of them east,
    /// recorded `step` tens of seconds in: the fix it stands for, wherever
    /// the line draws it, carries the time that fix was recorded.
    private static func point(_ step: Double, east: Double = 0, inferred: Bool = false) -> RouteCoordinate {
        RouteCoordinate(
            latitude: step / 1000,
            longitude: east / 1000,
            timestamp: start.addingTimeInterval(step * 10),
            provenance: inferred ? .inferred : nil
        )
    }

    /// The trail, straight north: seven points.
    private static let saved = (0...6).map { point(Double($0)) }
    /// The fixes that were recorded, a little east of it.
    private static let raw = (0...6).map { point(Double($0), east: 0.3) }

    /// The stretch from the third point to the fifth was moved onto the
    /// trail, with the line either side left alone.
    private static let snapped = RouteAssembly(
        pieces: [.kept(0...2), .check(0), .kept(4...6)],
        checks: [RouteCheck(id: 0, kind: .snapped, savedChoice: .matched, savedRange: 2...4, rawRange: 2...4)]
    )

    @Test("with every stretch as it was saved, the line is the saved line")
    func asSaved() {
        let line = Self.snapped.line(saved: Self.saved, raw: Self.raw)

        #expect(line.route == Self.saved)
        #expect(line.checkRanges == [0: 2...4])
        #expect(line.pieceRanges == [0...2, 2...4, 4...6], "the pieces share the points they meet at")
        #expect(Self.snapped.isAsSaved)
    }

    @Test("a stretch handed back to GPS is drawn with its fixes, between the line either side")
    func gpsStretch() {
        var assembly = Self.snapped
        assembly.checks[0].choice = .gps

        let line = assembly.line(saved: Self.saved, raw: Self.raw)

        // The trail up to the stretch, the fixes after the one it begins at,
        // the trail after it. Where the two meet, one fix is drawn on the
        // trail by the one and where it was recorded by the other, and it is
        // written once: the line keeps the point it already has.
        #expect(line.route == Array(Self.saved[0...2]) + Array(Self.raw[3...4]) + Array(Self.saved[5...6]))
        #expect(line.checkRanges == [0: 2...4])
        #expect(line.pieceRanges == [0...2, 2...4, 4...6], "the pieces share the fixes they meet at")
        #expect(!assembly.isAsSaved)
    }

    @Test("an answer changed and changed back gives the line there was")
    func thereAndBack() {
        var assembly = Self.snapped
        assembly.checks[0].choice = .gps
        assembly.checks[0].isChecked = true
        let back = assembly.asSaved

        #expect(back.line(saved: Self.saved, raw: Self.raw).route == Self.saved)
        #expect(back.checks[0].isChecked, "a look is kept when the answer goes back")
    }

    @Test("an ambiguous stretch takes one of its routes, and is its fixes otherwise")
    func alternative() {
        let detour = [Self.point(2), Self.point(3, east: -2), Self.point(4)]
        var assembly = RouteAssembly(
            pieces: [.kept(0...2), .check(4), .kept(4...6)],
            checks: [
                RouteCheck(
                    id: 4,
                    kind: .ambiguous,
                    savedChoice: .gps,
                    savedRange: 2...4,
                    rawRange: 2...4,
                    alternatives: [RouteCheck.Alternative(id: 1, points: detour)]
                ),
            ]
        )
        #expect(assembly.checks[0].availableChoices == [.gps, .alternative(1)])
        #expect(assembly.line(saved: Self.saved, raw: []).route == Self.saved)

        assembly.checks[0].choice = .alternative(1)
        let line = assembly.line(saved: Self.saved, raw: [])

        // The detour starts and ends where the line already is, so each of
        // those points is written once.
        #expect(line.route == [0, 1, 2].map { Self.point(Double($0)) } + [detour[1]] + Array(Self.saved[4...6]))
        #expect(line.checkRanges == [4: 2...4])

        assembly.checks[0].choice = .alternative(9)
        #expect(assembly.line(saved: Self.saved, raw: []).route == Self.saved, "a route it never had changes nothing")
    }

    @Test("a straight line across a gap is still a guess")
    func gapByGPS() throws {
        var assembly = RouteAssembly(
            pieces: [.kept(0...2), .check(0), .kept(4...6)],
            checks: [
                RouteCheck(
                    id: 0,
                    kind: .gap,
                    savedChoice: .matched,
                    savedRange: 2...4,
                    rawRange: 2...3,
                    unobservedSeconds: 900
                ),
            ]
        )
        assembly.checks[0].choice = .gps

        let line = assembly.line(saved: Self.saved, raw: Self.raw)

        let range = try #require(line.checkRanges[0])
        #expect(line.route[range.upperBound].isInferred)
        #expect(!line.route[range.lowerBound].isInferred)
    }

    @Test("a gap nothing crosses is a notice, with one way to draw it")
    func unbridgedGap() {
        let check = RouteCheck(
            id: 0,
            kind: .gap,
            savedChoice: .gps,
            savedRange: 2...3,
            rawRange: 2...3,
            isBridged: false
        )

        #expect(check.availableChoices == [.gps])
        #expect(!check.isQuestion)
    }

    @Test("two stretches that meet share the point they meet at")
    func adjacentChecks() {
        var assembly = RouteAssembly(
            pieces: [.check(0), .check(1), .kept(4...6)],
            checks: [
                RouteCheck(id: 0, kind: .snapped, savedChoice: .matched, savedRange: 0...2, rawRange: 0...2),
                RouteCheck(id: 1, kind: .snapped, savedChoice: .matched, savedRange: 2...4, rawRange: 2...4),
            ]
        )
        #expect(assembly.line(saved: Self.saved, raw: Self.raw).route == Self.saved)
        #expect(assembly.uncheckedCount == 2)

        assembly.checks[0].choice = .gps
        assembly.checks[0].isChecked = true
        let line = assembly.line(saved: Self.saved, raw: Self.raw)

        // No stray point of the trail before the first fix: the line begins
        // where the recording did. And the fix the two stretches meet at is
        // one point, where the first left it, not a step of no time to where
        // the second drew it.
        #expect(line.route == Array(Self.raw[0...2]) + Array(Self.saved[3...6]))
        #expect(line.checkRanges == [0: 0...2, 1: 2...4])
        #expect(assembly.uncheckedCount == 1)
    }

    @Test("one fix is the time it was recorded wherever it is drawn, and with no time the spot and the pause")
    func theSameFix() {
        #expect(RouteAssembly.isSameFix(Self.saved[2], Self.raw[2]), "on the trail and where it was recorded")
        #expect(!RouteAssembly.isSameFix(Self.saved[2], Self.raw[3]), "the next fix is another")

        let spot = RouteCoordinate(latitude: Self.saved[2].latitude, longitude: Self.saved[2].longitude)
        let aside = RouteCoordinate(latitude: Self.raw[2].latitude, longitude: Self.raw[2].longitude)
        #expect(RouteAssembly.isSameFix(spot, Self.saved[2]), "with no time, the spot it stands on")
        #expect(!RouteAssembly.isSameFix(spot, aside), "and not one a little way off")
        var resumed = spot
        resumed.boundary = .paused
        #expect(!RouteAssembly.isSameFix(spot, resumed), "a pause arriving there is never written over")
        #expect(RouteAssembly.isSameFix(resumed, resumed))
    }

    @Test("it survives the trip through a record's field")
    func coding() throws {
        var assembly = Self.snapped
        assembly.checks[0].choice = .gps
        assembly.checks[0].trailName = "Soleleitungsweg"

        let decoded = try JSONDecoder().decode(RouteAssembly.self, from: JSONEncoder().encode(assembly))

        #expect(decoded == assembly)
        #expect(decoded.join == .fix)
    }

    /// A line a 1.7 build saved with a stretch kept as its fixes: the fix at
    /// either end of it written twice, on the trail and where it was
    /// recorded.
    private static let savedByAnEarlierBuild = Array(saved[0...2]) + Array(raw[2...4]) + Array(saved[4...6])

    /// `assembly` as a 1.7 build wrote it, saying nothing of its join.
    private static func asAnEarlierBuildWrote(_ assembly: RouteAssembly) throws -> RouteAssembly {
        var record = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(assembly)) as? [String: Any])
        record.removeValue(forKey: "join")
        return try JSONDecoder().decode(RouteAssembly.self, from: JSONSerialization.data(withJSONObject: record))
    }

    @Test("an assembly a 1.7 build saved is joined by place, as its cuts and steps were measured")
    func anEarlierBuildsJoin() throws {
        let detour = [Self.point(2), Self.point(3, east: -2), Self.point(4)]
        let kept = try Self.asAnEarlierBuildWrote(RouteAssembly(
            pieces: [.kept(0...2), .check(0), .kept(6...8)],
            checks: [
                RouteCheck(
                    id: 0,
                    kind: .ambiguous,
                    savedChoice: .gps,
                    savedRange: 3...5,
                    rawRange: 2...4,
                    alternatives: [RouteCheck.Alternative(id: 1, points: detour)]
                ),
            ]
        ))
        #expect(kept.join == .place)

        let asSaved = kept.line(saved: Self.savedByAnEarlierBuild, raw: Self.raw)
        #expect(asSaved.route == Self.savedByAnEarlierBuild, "the line it saved, every fix it wrote twice with it")
        #expect(asSaved.pieceRanges == [0...2, 3...5, 6...8])

        var onTheTrail = try Self.asAnEarlierBuildWrote(Self.snapped)
        onTheTrail.checks[0].choice = .gps
        let answered = onTheTrail.line(saved: Self.saved, raw: Self.raw)
        #expect(answered.route == Self.savedByAnEarlierBuild, "an answer drawn as that build drew it")
        #expect(answered.checkRanges == [0: 3...5])
    }

    @Test("a stretch naming points the line does not have draws nothing, and breaks nothing")
    func outOfRange() {
        let assembly = RouteAssembly(
            pieces: [.kept(0...2), .check(0), .kept(4...40)],
            checks: [RouteCheck(id: 0, kind: .snapped, savedChoice: .matched, savedRange: 20...24, rawRange: 2...4)]
        )

        let line = assembly.line(saved: Self.saved, raw: Self.raw)

        #expect(line.route == Array(Self.saved[0...2]))
        #expect(line.checkRanges.isEmpty)
    }

    @Test("a trace too short to hold a stretch leaves the stretch as it was saved")
    func aShortTraceLosesNothing() {
        var assembly = Self.snapped
        assembly.checks[0].choice = .gps

        let line = assembly.line(saved: Self.saved, raw: Array(Self.raw.prefix(2)))

        #expect(line.route == Self.saved)
        #expect(line.checkRanges[0] == 2...4)
    }

    @Test("an answer drawn from the trace cannot be drawn before the trace has come")
    func aMissingTraceDrawsNoFixes() {
        var assembly = Self.snapped
        let check = assembly.checks[0]
        #expect(RouteAssembly.canDraw(.matched, of: check, raw: []), "as it was saved, it needs nothing")
        #expect(!RouteAssembly.canDraw(.gps, of: check, raw: []))
        #expect(!RouteAssembly.canDraw(.gps, of: check, raw: Array(Self.raw.prefix(2))), "nor from part of it")
        #expect(RouteAssembly.canDraw(.gps, of: check, raw: Self.raw))
        #expect(assembly.isDrawable(raw: []))

        assembly.checks[0].choice = .gps

        #expect(!assembly.isDrawable(raw: []), "the fixes it is answered with are not on this device")
        #expect(assembly.isDrawable(raw: Self.raw))
        // A stretch saved as its fixes is drawn as it was saved, trace or none.
        let measured = RouteCheck(id: 1, kind: .ambiguous, savedChoice: .gps, savedRange: 2...4, rawRange: 2...4)
        #expect(RouteAssembly.canDraw(.gps, of: measured, raw: []))
        #expect(!RouteAssembly.canDraw(.alternative(3), of: measured, raw: Self.raw), "a route it was never offered")
    }
}

// swiftlint:enable no_magic_numbers
