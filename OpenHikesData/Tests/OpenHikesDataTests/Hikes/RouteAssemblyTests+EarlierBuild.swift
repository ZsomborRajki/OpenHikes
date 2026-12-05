//
//  RouteAssemblyTests+EarlierBuild.swift
//  OpenHikesDataTests
//
//  An assembly a 1.7 build saved, whose record says nothing of how its
//  pieces are joined. That build joined them by place, and measured the
//  hike's cuts and steps on the line it put together so, so the record is
//  joined by place, unless the two joins draw it alike and nothing measured
//  on it can move — see ``RouteAssembly/join``.
//

import Foundation
@testable import OpenHikesData
import Testing

// swiftlint:disable no_magic_numbers

extension RouteAssemblyTests {
    /// A line a 1.7 build saved with a stretch kept as its fixes: the fix at
    /// either end of it written twice, on the trail and where it was
    /// recorded.
    static let savedByAnEarlierBuild = Array(saved[0...2]) + Array(raw[2...4]) + Array(saved[4...6])

    /// The pieces of ``savedByAnEarlierBuild``: an ambiguous stretch kept as
    /// its fixes, beginning on the point after the trail's end and ending on
    /// the point before the trail begins again.
    static let keptAsItsFixes = RouteAssembly(
        pieces: [.kept(0...2), .check(0), .kept(6...8)],
        checks: [
            RouteCheck(
                id: 0,
                kind: .ambiguous,
                savedChoice: .gps,
                savedRange: 3...5,
                rawRange: 2...4,
                alternatives: [RouteCheck.Alternative(id: 1, points: [point(2), point(3, east: -2), point(4)])]
            ),
        ]
    )

    /// Two stretches on the trail meeting on one point, as Stop saves them.
    static let twoOnTheTrail = RouteAssembly(
        pieces: [.check(0), .check(1), .kept(4...6)],
        checks: [
            RouteCheck(id: 0, kind: .snapped, savedChoice: .matched, savedRange: 0...2, rawRange: 0...2),
            RouteCheck(id: 1, kind: .snapped, savedChoice: .matched, savedRange: 2...4, rawRange: 2...4),
        ]
    )

    /// ``snapped`` with its stretch handed back to its fixes.
    static var snappedAnsweredByItsFixes: RouteAssembly {
        var answered = snapped
        answered.checks[0].choice = .gps
        return answered
    }

    /// `assembly` as a 1.7 build wrote it, saying nothing of its join.
    static func asAnEarlierBuildWrote(_ assembly: RouteAssembly) throws -> RouteAssembly {
        var record = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(assembly)) as? [String: Any])
        record.removeValue(forKey: "join")
        return try JSONDecoder().decode(RouteAssembly.self, from: JSONSerialization.data(withJSONObject: record))
    }

    @Test("a record with a fix written twice is joined by place, as its cuts and steps were measured")
    func anEarlierBuildsDoubledFix() throws {
        let earlier = try Self.asAnEarlierBuildWrote(Self.keptAsItsFixes)
        #expect(earlier.join == .place)

        let line = earlier.line(saved: Self.savedByAnEarlierBuild, raw: Self.raw)
        #expect(line.route == Self.savedByAnEarlierBuild, "the line it saved, every fix it wrote twice with it")
        #expect(line.pieceRanges == [0...2, 3...5, 6...8])
    }

    @Test("a record with an answer a 1.7 build changed is drawn as that build drew it")
    func anEarlierBuildsAnswer() throws {
        let earlier = try Self.asAnEarlierBuildWrote(Self.snappedAnsweredByItsFixes)
        #expect(earlier.join == .place)

        let line = earlier.line(saved: Self.saved, raw: Self.raw)
        #expect(line.route == Self.savedByAnEarlierBuild, "the trace's ends beside the trail's")
        #expect(line.checkRanges == [0: 3...5])
    }

    @Test("a record whose pieces meet on shared points, every answer as saved, is joined by the fix")
    func anEarlierRecordDrawnAlike() throws {
        for assembly in [Self.snapped, Self.twoOnTheTrail] {
            // Looked at on a 1.7 build, which wrote the record again.
            var looked = assembly
            for index in looked.checks.indices { looked.checks[index].isChecked = true }
            var earlier = try Self.asAnEarlierBuildWrote(looked)
            #expect(earlier.join == .fix)
            #expect(earlier.line(saved: Self.saved, raw: Self.raw).route == Self.saved)

            // Answered here, the fix where the stretch meets the trail is
            // written once: no step of no time between two places for it.
            earlier.checks[0].choice = .gps
            let route = earlier.line(saved: Self.saved, raw: Self.raw).route
            #expect(zip(route, route.dropFirst()).allSatisfy { $0.timestamp != $1.timestamp })
        }
    }

    @Test("the two joins draw a record alike where it is joined by the fix, and apart where it is not")
    func theJoinsAgreeWhereTheFixJoins() {
        let records = [
            (Self.snapped, Self.saved),
            (Self.twoOnTheTrail, Self.saved),
            (Self.keptAsItsFixes, Self.savedByAnEarlierBuild),
            (Self.snappedAnsweredByItsFixes, Self.saved),
        ]
        for (assembly, savedLine) in records {
            var byPlace = assembly
            byPlace.join = .place
            var byFix = assembly
            byFix.join = .fix
            let alike = byPlace.line(saved: savedLine, raw: Self.raw) == byFix.line(saved: savedLine, raw: Self.raw)
            let joined = RouteAssembly.earlierJoin(pieces: assembly.pieces, checks: assembly.checks)
            #expect(alike == (joined == .fix), "\(assembly.pieces)")
        }
    }
}

// swiftlint:enable no_magic_numbers
