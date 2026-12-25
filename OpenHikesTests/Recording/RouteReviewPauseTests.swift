//
//  RouteReviewPauseTests.swift
//  OpenHikesTests
//
//  A pause is not trail (`RouteBoundary`), so the leg across one is in no
//  section the hiker is asked about, and each side of it is asked about on its
//  own.
//
//  The paused leg is then ground the line keeps between two checks, and it
//  meets each at a fix they share: the one paused at, and the one resumed at.
//  A side handed to GPS draws that fix where it was recorded, and the paused
//  leg where the matcher put it. Stop's join and the rebuild's have to write it
//  once, or the line pauses twice: see `RouteAssembly.isSameFix(_:_:)` and
//  `RouteAssembly.isResumedAt(_:_:)`.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Route review across a pause")
struct RouteReviewPauseTests {
    private let start = Date(timeIntervalSince1970: 1_750_000_000)
    /// The trail's longitude. It runs due north from ``south`` to ``north``.
    private let trail = 12.8600
    private let south = 47.6300
    private let north = 47.6310
    /// About 7.5 m east of the trail, well past
    /// ``RouteReviewSection/movedThresholdMeters``.
    private let walked = 12.86010
    /// About 22 m of latitude.
    private let step = 0.0002

    /// Fix `index` of a walk north beside the trail.
    private func fix(_ index: Int, resumed: Bool = false, byWidget: Bool = false) -> RecordingPoint {
        var flags: RecordingPointFlags = []
        if resumed { flags.insert(.resumed) }
        if byWidget { flags.insert(.widgetSourced) }
        return RecordingPoint(
            latitude: south + step * Double(index),
            longitude: walked,
            timestamp: start.addingTimeInterval(Double(index) * 10),
            horizontalAccuracy: 5,
            elevation: 600,
            flags: flags
        )
    }

    /// The same fix where a matcher would put it on the trail.
    private func onTrail(_ point: RecordingPoint) -> RecordingPoint {
        RecordingPoint(
            latitude: point.latitude,
            longitude: trail,
            timestamp: point.timestamp,
            horizontalAccuracy: point.horizontalAccuracy,
            elevation: point.elevation,
            flags: point.flags
        )
    }
}

// MARK: - The matcher's own legs

extension RouteReviewPauseTests {
    private var ridge: TrailGraph {
        TrailGraph(
            points: [1: (south, trail), 2: (north, trail)],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Ridge Path")]
        )
    }

    /// Two fixes, a pause, two more.
    private var pausedWalk: [RecordingPoint] {
        [fix(0), fix(1), fix(2, resumed: true), fix(3)]
    }

    private func savedPausedWalk() async throws -> PreparedRecording {
        try await RecordingPreparation.forSave(
            points: pausedWalk,
            startedAt: start,
            graph: ridge,
            gapDistances: [:]
        )
    }

    @Test("snapped walking either side of a pause is two sections, and neither holds the paused leg")
    func aPauseSplitsTheSnappedRun() throws {
        let result = TrailMatcher.match(points: pausedWalk, graph: ridge)
        try #require(result.legs.count == 3)
        // Drawn between two anchors on the trail, so it reads as moved.
        let paused = result.legs[1]
        #expect(paused.rawPoints.last?.flags.contains(.resumed) == true)
        #expect(RouteReviewSection.legMoved(paused))

        let sections = RouteReviewSection.sections(in: result)

        #expect(sections.map(\.legIndices) == [[0], [2]])
        #expect(sections.allSatisfy { $0.kind == .snapped })
    }

    @Test("Stop keeps one check for each side of a pause, and the paused leg as kept ground")
    func stopAsksAboutEachSideOnItsOwn() async throws {
        let prepared = try await savedPausedWalk()
        let assembly = try #require(prepared.assembly)

        #expect(assembly.checks.map(\.rawRange) == [0...1, 2...3])
        try #require(assembly.checks.count == 2)
        try #require(assembly.pieces.count == 3, "\(assembly.pieces)")
        #expect(assembly.pieces[0] == .check(assembly.checks[0].id))
        #expect(assembly.pieces[2] == .check(assembly.checks[1].id))
        if case .check = assembly.pieces[1] {
            Issue.record("the paused leg is a question of its own")
        }
        #expect(prepared.route.count { $0.isPauseBoundary } == 1)

        let line = assembly.line(saved: prepared.route, raw: prepared.rawRoute)
        #expect(line.route == prepared.route)
        #expect(fixesNotWrittenOnce(in: line.route).isEmpty)
        expectNoCheckAcrossAPause(line)

        // With every section at its default the join draws the matcher's own
        // line, the fix the walk resumed at where the matcher put it.
        let match = TrailMatcher.match(points: pausedWalk, graph: ridge)
        let defaults = RouteReviewSection.defaultLegChoices(of: RouteReviewSection.sections(in: match))
        #expect(match.points(resolving: defaults) == match.points)
        #expect((metersOffItsFix(prepared.route[2]) ?? 0) > 5, "the fix it resumed at, on the trail")
    }

    /// A fix the widget took after Resume can open the run: see
    /// `RecordingResumeMark`.
    @Test("a pause the widget's fix resumed at splits the checks as one the phone's resumed at")
    func aPauseTheWidgetResumedSplitsTheChecks() async throws {
        let walk = [fix(0), fix(1), fix(2, resumed: true, byWidget: true), fix(3)]

        let prepared = try await RecordingPreparation.forSave(
            points: walk,
            startedAt: start,
            graph: ridge,
            gapDistances: [:]
        )

        let assembly = try #require(prepared.assembly)
        #expect(assembly.checks.map(\.rawRange) == [0...1, 2...3])
        #expect(prepared.route.count { $0.isPauseBoundary } == 1)
        expectNoCheckAcrossAPause(assembly.line(saved: prepared.route, raw: prepared.rawRoute))
    }

    private func fixesNotWrittenOnce(in route: [RouteCoordinate]) -> [Date] {
        pausedWalk.map(\.timestamp).filter { time in route.count { $0.timestamp == time } != 1 }
    }

    /// The line Stop would have saved with the checks at `positions` handed to
    /// GPS: the matcher's legs, joined as Stop joins them.
    private func atStop(gpsAt positions: [Int]) -> [RouteCoordinate] {
        let match = TrailMatcher.match(points: pausedWalk, graph: ridge)
        let sections = RouteReviewSection.sections(in: match)
        var choices = RouteReviewSection.defaultLegChoices(of: sections)
        for position in positions {
            for legIndex in sections[position].legIndices { choices[legIndex] = .gps }
        }
        return match.points(resolving: choices).map(\.routeCoordinate)
    }

    private func metersOffItsFix(_ point: RouteCoordinate) -> Double? {
        pausedWalk.first { $0.timestamp == point.timestamp }.map { fix in
            RouteGeometry.distanceMeters(from: fix.coordinate, to: point.clCoordinate)
        }
    }

    /// A pause may only arrive at a check's first point.
    private func expectNoCheckAcrossAPause(_ line: RouteAssembly.Line) {
        for (id, range) in line.checkRanges {
            let crossesThePause = line.route[range].dropFirst().contains(where: \.isPauseBoundary)
            #expect(!crossesThePause, "check \(id) runs across the pause")
        }
    }

    @Test("handing the walk before a pause to GPS leaves the walk after it as it was saved")
    func gpsBeforeAPauseKeepsTheWalkAfterIt() async throws {
        let prepared = try await savedPausedWalk()
        var assembly = try #require(prepared.assembly)
        try #require(assembly.checks.count == 2)
        let (before, after) = (assembly.checks[0].id, assembly.checks[1].id)
        let saved = assembly.line(saved: prepared.route, raw: prepared.rawRoute)
        let savedAfter = try #require(saved.checkRanges[after])

        assembly.checks[0].choice = .gps
        let line = assembly.line(saved: prepared.route, raw: prepared.rawRoute)

        let gpsRange = try #require(line.checkRanges[before])
        #expect(Array(line.route[gpsRange]) == Array(prepared.rawRoute[0...1]))
        let afterRange = try #require(line.checkRanges[after])
        #expect(Array(line.route[afterRange]) == Array(prepared.route[savedAfter]))
        #expect(line.route.count { $0.isPauseBoundary } == 1)
        #expect(fixesNotWrittenOnce(in: line.route).isEmpty)
        expectNoCheckAcrossAPause(line)
        #expect(line.route == atStop(gpsAt: [0]))
    }

    /// Of the two places the fix the walk resumed at was drawn, the GPS
    /// stretch's is kept: see `RouteAssembly.isResumedAt(_:_:)`.
    @Test("handing the walk after a pause to GPS draws it from where the walk resumed, with one pause")
    func gpsAfterAPauseKeepsOnePause() async throws {
        let prepared = try await savedPausedWalk()
        var assembly = try #require(prepared.assembly)
        try #require(assembly.checks.count == 2)
        let (before, after) = (assembly.checks[0].id, assembly.checks[1].id)
        let saved = assembly.line(saved: prepared.route, raw: prepared.rawRoute)
        let savedBefore = try #require(saved.checkRanges[before])

        assembly.checks[1].choice = .gps
        let line = assembly.line(saved: prepared.route, raw: prepared.rawRoute)

        #expect(line.route.count { $0.isPauseBoundary } == 1)
        #expect(fixesNotWrittenOnce(in: line.route).isEmpty)
        let beforeRange = try #require(line.checkRanges[before])
        #expect(Array(line.route[beforeRange]) == Array(prepared.route[savedBefore]))
        let gpsRange = try #require(line.checkRanges[after])
        let resumedAt = line.route[gpsRange.lowerBound]
        #expect(resumedAt.isPauseBoundary)
        #expect((metersOffItsFix(resumedAt) ?? .infinity) < 0.01, "the fix it resumed at, where it was recorded")
        #expect(Array(line.route[gpsRange]) == Array(prepared.rawRoute[2...3]))
        expectNoCheckAcrossAPause(line)
        #expect(line.route == atStop(gpsAt: [1]))
    }

    @Test("handing the walk on both sides of a pause to GPS draws every fix where it was recorded, with one pause")
    func gpsOnBothSidesKeepsOnePause() async throws {
        let prepared = try await savedPausedWalk()
        var assembly = try #require(prepared.assembly)
        try #require(assembly.checks.count == 2)
        let (before, after) = (assembly.checks[0].id, assembly.checks[1].id)

        assembly.checks[0].choice = .gps
        assembly.checks[1].choice = .gps
        let line = assembly.line(saved: prepared.route, raw: prepared.rawRoute)

        #expect(line.route.count { $0.isPauseBoundary } == 1)
        #expect(fixesNotWrittenOnce(in: line.route).isEmpty)
        let beforeRange = try #require(line.checkRanges[before])
        #expect(Array(line.route[beforeRange]) == Array(prepared.rawRoute[0...1]))
        let afterRange = try #require(line.checkRanges[after])
        #expect(Array(line.route[afterRange]) == Array(prepared.rawRoute[2...3]))
        let worst = line.route.compactMap(metersOffItsFix).max() ?? .infinity
        #expect(worst < 0.01, "every point where its fix was recorded")
        #expect(line.route == prepared.rawRoute)
        expectNoCheckAcrossAPause(line)
        #expect(line.route == atStop(gpsAt: [0, 1]))
    }
}

// MARK: - Legs at the edges of a pause

/// Legs written out by hand, for the neighbours a pause can have that one
/// trail does not produce.
extension RouteReviewPauseTests {
    private enum Drawn {
        case asRecorded
        case onTrail
    }

    /// Leg `index`, from fix `index` to the next.
    private func leg(
        _ index: Int,
        drawn: Drawn = .onTrail,
        resumes: Bool = false,
        alternatives: [TrailMatchAlternative] = [],
        unobserved: TimeInterval? = nil
    ) -> TrailMatchLeg {
        let raw = [fix(index), fix(index + 1, resumed: resumes)]
        return TrailMatchLeg(
            index: index,
            defaultPoints: drawn == .onTrail ? raw.map(onTrail) : raw,
            rawPoints: raw,
            alternatives: alternatives,
            trailNames: drawn == .onTrail ? ["Ridge Path"] : [],
            isInferred: unobserved != nil,
            unobservedDuration: unobserved,
            isBridged: false
        )
    }

    private func reviewSections(_ legs: [TrailMatchLeg]) -> [RouteReviewSection] {
        var points: [RecordingPoint] = []
        for leg in legs { points.appendJoiningRoute(leg.defaultPoints) }
        let result = TrailMatchResult(
            points: points,
            currentTrail: nil,
            legs: legs
        )
        return RouteReviewSection.sections(in: result)
    }

    private var alternative: TrailMatchAlternative {
        TrailMatchAlternative(id: 0, points: [onTrail(fix(0)), onTrail(fix(1))], trailNames: ["North Fork"])
    }

    @Test("a pause after an ambiguous leg starts no snapped section of its own")
    func aPauseAfterAnAmbiguousLeg() {
        let sections = reviewSections([
            leg(0, drawn: .asRecorded, alternatives: [alternative]),
            leg(1, resumes: true),
            leg(2),
        ])

        #expect(sections.map(\.legIndices) == [[0], [2]])
        #expect(sections.map(\.kind) == [.ambiguous, .snapped])
    }

    @Test("a pause after a gap starts no snapped section of its own")
    func aPauseAfterAGap() {
        let sections = reviewSections([
            leg(0, drawn: .asRecorded, unobserved: 900),
            leg(1, resumes: true),
            leg(2),
        ])

        #expect(sections.map(\.legIndices) == [[0], [2]])
        #expect(sections.map(\.kind) == [.gap, .snapped])
    }

    @Test("a pause at either end of the walk joins no section")
    func aPauseAtEitherEnd() {
        let first = reviewSections([leg(0, resumes: true), leg(1), leg(2)])
        #expect(first.map(\.legIndices) == [[1, 2]])

        let last = reviewSections([leg(0), leg(1), leg(2, resumes: true)])
        #expect(last.map(\.legIndices) == [[0, 1]])
    }

    /// A short stretch the matcher left alone is absorbed into the run around
    /// it (``RouteReviewSection/absorbedUnmovedDistanceMeters``). A pause is not.
    @Test("a short pause the matcher left alone still ends the run")
    func aShortUnmovedPauseEndsTheRun() {
        let sections = reviewSections([leg(0), leg(1, drawn: .asRecorded, resumes: true), leg(2)])

        #expect(sections.map(\.legIndices) == [[0], [2]])
    }

    @Test("a paused leg drawn as moved is no question on its own")
    func aMovedPauseAloneIsNoSection() {
        let sections = reviewSections([
            leg(0, drawn: .asRecorded),
            leg(1, resumes: true),
            leg(2, drawn: .asRecorded),
        ])

        #expect(sections.isEmpty)
    }
}
