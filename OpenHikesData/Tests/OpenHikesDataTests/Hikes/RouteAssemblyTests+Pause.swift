//
//  RouteAssemblyTests+Pause.swift
//  OpenHikesDataTests
//
//  A recording snapped to the trail either side of a pause: a check for the
//  walking before it, the paused leg kept between, a check for the walking
//  after it. The fix the walk resumed at is the paused leg's last point and
//  the second check's first. It begins that walking and ends none, so it is
//  drawn where the second check's answer draws it — see
//  ``RouteAssembly/isResumedAt(_:_:)``.
//

import Foundation
@testable import OpenHikesData
import Testing

// swiftlint:disable no_magic_numbers

extension RouteAssemblyTests {
    /// Where the walk resumed, in ``savedAcrossAPause`` and ``rawAcrossAPause``.
    static let resumedAt = 3

    /// `line` with a pause arriving at ``resumedAt``.
    static func pausing(_ line: [RouteCoordinate]) -> [RouteCoordinate] {
        line.indices.map { index in
            var point = line[index]
            if index == resumedAt { point.boundary = .paused }
            return point
        }
    }

    /// The trail, paused between its third point and its fourth.
    static let savedAcrossAPause = pausing(saved)
    /// The fixes that were recorded, a little east of it.
    static let rawAcrossAPause = pausing(raw)

    /// The walking either side of the pause moved onto the trail, each its
    /// own check, and the paused leg kept between them, as Stop saves it.
    static let snappedAcrossAPause = RouteAssembly(
        pieces: [.check(0), .kept(2...3), .check(1)],
        checks: [
            RouteCheck(id: 0, kind: .snapped, savedChoice: .matched, savedRange: 0...2, rawRange: 0...2),
            RouteCheck(id: 1, kind: .snapped, savedChoice: .matched, savedRange: 3...6, rawRange: 3...6),
        ]
    )

    @Test("with both sides of a pause as they were saved, the line is the saved line, joined either way")
    func acrossAPauseAsSaved() {
        for join in [RouteAssembly.Join.fix, .place] {
            var assembly = Self.snappedAcrossAPause
            assembly.join = join

            let line = assembly.line(saved: Self.savedAcrossAPause, raw: Self.rawAcrossAPause)

            #expect(line.route == Self.savedAcrossAPause, "\(join)")
            #expect(line.pieceRanges == [0...2, 2...3, 3...6], "\(join)")
        }
        let joined = RouteAssembly.earlierJoin(
            pieces: Self.snappedAcrossAPause.pieces,
            checks: Self.snappedAcrossAPause.checks
        )
        #expect(joined == .fix, "a 1.7 build's record of it draws alike, so the fix joins it")
    }

    @Test("the walk after a pause handed back to GPS begins where the walk resumed was recorded")
    func gpsAfterAPause() {
        var assembly = Self.snappedAcrossAPause
        assembly.checks[1].choice = .gps

        let line = assembly.line(saved: Self.savedAcrossAPause, raw: Self.rawAcrossAPause)

        #expect(line.route == Array(Self.savedAcrossAPause[0...2]) + Array(Self.rawAcrossAPause[3...6]))
        #expect(line.checkRanges == [0: 0...2, 1: 3...6])
        #expect(line.route.count(where: \.isPauseBoundary) == 1)
    }

    @Test("both sides of a pause handed back to GPS draw every fix where it was recorded")
    func gpsOnBothSidesOfAPause() {
        var assembly = Self.snappedAcrossAPause
        assembly.checks[0].choice = .gps
        assembly.checks[1].choice = .gps

        let line = assembly.line(saved: Self.savedAcrossAPause, raw: Self.rawAcrossAPause)

        #expect(line.route == Self.rawAcrossAPause)
        #expect(line.pieceRanges == [0...2, 2...3, 3...6])
    }

    /// A 1.7 build joined by place and kept the line's end wherever it
    /// joined, so a record it reads that way is drawn as it drew it.
    @Test("joined by place, the walk after a pause handed to GPS is drawn as a 1.7 build drew it")
    func gpsAfterAPauseByPlace() {
        var assembly = Self.snappedAcrossAPause
        assembly.join = .place
        assembly.checks[1].choice = .gps

        let line = assembly.line(saved: Self.savedAcrossAPause, raw: Self.rawAcrossAPause)

        #expect(line.route == Array(Self.savedAcrossAPause[0...3]) + Array(Self.rawAcrossAPause[3...6]))
    }
}

// swiftlint:enable no_magic_numbers
