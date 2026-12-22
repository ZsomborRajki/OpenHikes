//
//  RouteEditChecksTests+EarlierBuild.swift
//  OpenHikesTests
//
//  *Edit Route* on a hike a 1.7 build saved. That build joined a line's
//  pieces by place alone, so where a stretch on the trail met one drawn as
//  its fixes it wrote the fix twice, a few metres apart, and a trim or a
//  step it saved is a distance along that line. Put together by the fix
//  instead, the line is shorter by every such connector, and a step past one
//  moves, or falls off the end and is lost. So the line is put together as
//  that build put it together — see ``RouteAssembly/Join``.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import Testing

extension RouteEditChecksTests {
    /// The whole line a 1.7 build drew with the stretch answered by its
    /// fixes: the trace's ends kept beside the trail's, a step of about 7.5 m
    /// out to the trace and one back.
    static let earlierWholeUnderGPS = Array(saved[0...Line.stretch.lowerBound]) + Array(raw[Line.stretch])
        + Array(saved[Line.stretch.upperBound...10])

    /// `edit` as a 1.7 build wrote it: its assembly says nothing of how its
    /// pieces are joined.
    static func asAnEarlierBuildWrote(_ edit: RouteEdit) throws -> Data {
        let data = try RouteEdit.encoder().encode(edit)
        var record = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var assembly = try #require(record["assembly"] as? [String: Any])
        assembly.removeValue(forKey: "join")
        record["assembly"] = assembly
        return try JSONSerialization.data(withJSONObject: record)
    }

    @Test("a hike a 1.7 build edited opens on the line its steps and its cuts were made on")
    func anEarlierBuildsEditKeepsItsGround() async throws {
        let context = try Fixture.modelContext()
        let whole = Self.earlierWholeUnderGPS
        let length = try #require(RouteTrim.distances(along: whole).last)
        // A stretch taken out near the end, past both steps out to the trace
        // and back: put together without them, the line ends before it.
        let paused = (length - 12).rounded()...(length - 2).rounded()
        let steps = [RouteStep.pause(paused)]
        let stepped = RouteSteps.applying(steps, to: whole).route
        // A start cut past the first step out to the trace.
        let trim = (Self.savedDistances[5]).rounded()...(length - 20).rounded()
        let kept = RouteTrim.trimmed(stepped, keeping: trim)
        #expect(kept.count > 1)

        let hike = Fixture.hike(in: context, route: kept)
        hike.originalRoute = Self.saved
        hike.rawRoute = Self.raw
        var assembly = Self.assembly
        assembly.checks[0].choice = .gps
        assembly.checks[0].isChecked = true
        var edit = RouteEdit(assembly: assembly, trim: trim)
        edit.original = RouteEdit.Original(distanceMeters: Self.savedDistances[10], date: hike.date)
        edit.routeSteps = steps
        edit.lineRevision = TrailWalkRecord.routeRevision(of: kept)
        hike.routeEditData = try Self.asAnEarlierBuildWrote(edit)
        try context.save()
        #expect(hike.routeEdit?.routeSteps == steps)

        let session = await visit(hike, in: context)

        let line = try #require(session.line)
        #expect(line.route == stepped, "the line the step was made on, with the step made")
        #expect(line.applied.lastStepChangedLine, "the stretch taken out is still taken out")
        #expect(!session.hasChanges)
        let start = try #require(session.spot(of: .start)).coordinate
        let first = try #require(kept.first).clCoordinate
        #expect(RouteGeometry.distanceMeters(from: start, to: first) < 0.01, "the cut stands where the hike begins")
    }

    /// The whole line a 1.7 build drew with the first of two stretches on
    /// the trail answered by its fixes, and the second as it was saved: the
    /// first stretch's ends kept beside the trail's, and the second sharing
    /// a point with the line either side.
    static let earlierWholeUnderAnAnswer = Array(saved[0...1]) + Array(raw[1...3]) + Array(saved[3...10])

    /// That line with the second stretch answered by its fixes too.
    static let earlierWholeUnderTwoAnswers = Array(saved[0...1]) + Array(raw[1...3]) + Array(saved[3...6])
        + Array(raw[6...8]) + Array(saved[8...10])

    @Test("a cut on a line a 1.7 build answered keeps its ground when an answer before it changes here")
    func anEarlierBuildsCutFollowsItsGround() async throws {
        let context = try Fixture.modelContext()
        var answered = RouteAssembly(
            pieces: [.kept(0...1), .check(1), .kept(3...6), .check(2), .kept(8...10)],
            checks: [
                RouteCheck(id: 1, kind: .snapped, savedChoice: .matched, savedRange: 1...3, rawRange: 1...3),
                RouteCheck(id: 2, kind: .snapped, savedChoice: .matched, savedRange: 6...8, rawRange: 6...8),
            ]
        )
        answered.checks[0].choice = .gps
        answered.checks[0].isChecked = true
        let hike = Fixture.hike(in: context, route: Self.earlierWholeUnderAnAnswer)
        hike.originalRoute = Self.saved
        hike.rawRoute = Self.raw
        var edit = RouteEdit(assembly: answered)
        edit.original = RouteEdit.Original(distanceMeters: Self.savedDistances[10], date: hike.date)
        edit.lineRevision = TrailWalkRecord.routeRevision(of: Self.earlierWholeUnderAnAnswer)
        hike.routeEditData = try Self.asAnEarlierBuildWrote(edit)
        try context.save()
        let session = await visit(hike, in: context)
        #expect(session.line?.route == Self.earlierWholeUnderAnAnswer, "drawn as the build that answered it drew it")
        // On the ground after the second stretch, which shares its first
        // point with that stretch until the stretch is answered by its fixes.
        let ninth = try #require(session.line?.route.firstIndex(of: Self.saved[9]))
        session.move(.end, to: try #require(session.line?.distances[ninth]))

        await session.choose(.gps, forCheck: 2)

        #expect(session.line?.route == Self.earlierWholeUnderTwoAnswers)
        let end = try #require(session.spot(of: .end)).coordinate
        #expect(RouteGeometry.distanceMeters(from: end, to: Self.saved[9].clCoordinate) < 0.01)
    }

    @Test("a hike recorded here and looked at on a 1.7 build writes each fix once when it is answered here")
    func aLookFromAnEarlierBuildKeepsTheFixJoin() async throws {
        let context = try Fixture.modelContext()
        let hike = try recording(in: context)
        // *Looks Good* on a 1.7 build writes the record again without
        // saying how its pieces are joined.
        hike.routeEditData = try Self.asAnEarlierBuildWrote(try #require(hike.routeEdit).looked)
        try context.save()
        let session = await visit(hike, in: context)

        await session.choose(.gps, forCheck: Line.checkID)

        let route = try #require(session.line?.route)
        #expect(route.count == Self.saved.count, "one point a fix")
        #expect(zip(route, route.dropFirst()).allSatisfy { $0.timestamp != $1.timestamp })
    }
}
