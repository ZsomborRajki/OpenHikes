//
//  LibraryTotalsWalkHighestTests.swift
//  OpenHikesTests
//
//  The height a walk along a saved trail holds *Highest* by: the highest its
//  own stretches reached, and not the trail's summit (#1720). Two kilometres
//  along the foot of a trail are a walk at the foot, and a record set there
//  was a summit nobody climbed.
//
//  Run through the real sweep rather than through hand-built facts, because
//  the stretches are read there, along the route each walk was walked on.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

@Suite("Library totals' highest point of a walk")
struct LibraryTotalsWalkHighestTests {
    /// A line due north at `longitude`, a point every 0.0009° (about 100 m)
    /// at each of `heights`, whose first point resumes a recording after a
    /// pause when `resumes`.
    private static func piece(_ heights: [Double], longitude: Double, resumes: Bool = false) -> [RouteCoordinate] {
        heights.enumerated().map { step, height in
            RouteCoordinate(
                latitude: 47.0 + Double(step) * 0.0009,
                longitude: longitude,
                elevation: height,
                boundary: resumes && step == 0 ? .paused : nil
            )
        }
    }

    /// Four kilometres over a summit: from the trailhead at 1,000 m up to
    /// 1,400 m halfway, and down again.
    private static let summitTrail = piece((0...40).map { 1000 + 20 * Double(min($0, 40 - $0)) }, longitude: 11.0)

    /// How far along `trail` its point `index` stands.
    private static func distance(_ index: Int, along trail: [RouteCoordinate]) -> Double {
        RouteProfile(route: trail).distances[index]
    }

    /// One kilometre recorded a week before the walk, elsewhere, up to
    /// 1,250 m: higher than the foot of the summit trail, lower than its top.
    private static func recording() -> Hike {
        let recordedAt = TotalsFixture.walkedAt.addingTimeInterval(-7 * 86_400)
        let track = (0...10).map { step in
            RouteCoordinate(
                latitude: 47.0 + Double(step) * 0.0009,
                longitude: 12.0,
                elevation: 1000 + Double(step) * 25,
                timestamp: recordedAt.addingTimeInterval(Double(step) * 60)
            )
        }
        return Hike(title: "Recorded", distanceMeters: track.lengthMeters, date: recordedAt, route: track)
    }

    @Test("a walk along the foot of a trail reached the foot's height, not the summit's")
    func theFootIsNotTheSummit() async throws {
        let foot = Self.distance(5, along: Self.summitTrail)
        let library = try await TotalsFixture.library(along: Self.summitTrail, walking: [0, foot])

        let highest = try #require(library.totals.highest).outing
        #expect(highest.hikeID == library.trailID)
        #expect(highest.highestMeters == 1100, "not the summit's 1,400 m")
    }

    /// The record the issue saw taken: a walk at the foot held it over a
    /// recording that climbed higher.
    @Test("a recording that climbed higher keeps the record from a walk along the foot of a higher trail")
    func aHigherRecordingKeepsTheRecord() async throws {
        let recording = Self.recording()
        let foot = Self.distance(5, along: Self.summitTrail)
        let library = try await TotalsFixture.library(along: Self.summitTrail, walking: [0, foot], beside: [recording])

        let highest = try #require(library.totals.highest).outing
        #expect(highest.hikeID == recording.id)
        #expect(highest.highestMeters == 1250)
    }

    @Test("a walk over the summit reached it, whichever way it went")
    func overTheSummit() async throws {
        let above = Self.distance(25, along: Self.summitTrail)
        let below = Self.distance(15, along: Self.summitTrail)
        let library = try await TotalsFixture.library(along: Self.summitTrail, walking: [above, below])

        let highest = try #require(library.totals.highest).outing
        #expect(highest.hikeID == library.trailID)
        #expect(highest.highestMeters == 1400)
    }

    /// No point's height lies on a stretch inside one leg, and a height
    /// between the two at its ends is the line's guess, not a place the
    /// walk passed: unknown, as its climb is.
    @Test("a walk whose stretches hold no height reached none, and is no record")
    func noHeightOnTheStretches() async throws {
        let start = Self.distance(5, along: Self.summitTrail)
        let library = try await TotalsFixture.library(along: Self.summitTrail, walking: [start + 10, start + 60])

        #expect(library.totals.allTime.outings == 1)
        #expect(library.totals.longest?.outing.hikeID == library.trailID, "how far it went is still known")
        #expect(library.totals.highest == nil)
    }

    /// A recording paused at the end of a climb to 1,100 m, driven up to a
    /// pass and resumed at 1,800 m. The point it stopped on and the one it
    /// resumed on stand at one distance along it.
    @Test("a walk to where its trail was paused did not reach the height it resumed at")
    func toThePause() async throws {
        let trail = Self.piece([1000, 1025, 1050, 1075, 1100], longitude: 11.0)
            + Self.piece([1800, 1825, 1850], longitude: 11.05, resumes: true)
        let pause = Self.distance(4, along: trail)
        #expect(pause == Self.distance(5, along: trail), "the paused leg is no distance")
        let library = try await TotalsFixture.library(along: trail, walking: [0, pause])

        #expect(library.totals.highest?.outing.highestMeters == 1100, "not the pass's 1,800 m")
    }

    /// The same recording the other way up: paused on the pass, and resumed
    /// down in the valley.
    @Test("a walk from where its trail resumed did not reach the height it was paused at")
    func fromThePause() async throws {
        let trail = Self.piece([1800, 1825, 1850], longitude: 11.0)
            + Self.piece([1000, 1025, 1050, 1075, 1100], longitude: 11.05, resumes: true)
        let profile = RouteProfile(route: trail)
        let library = try await TotalsFixture.library(
            along: trail,
            walking: [profile.distances[3], profile.totalDistanceMeters]
        )

        #expect(library.totals.highest?.outing.highestMeters == 1100, "not the pass's 1,850 m")
    }

    /// A walk that set off from the point a recording resumed on, as the
    /// walk itself stores it. The matcher puts a fix at the very start of a
    /// piece a pause began one step past the join, so that it reads as that
    /// piece: the stretch begins just after the point, which the walk still
    /// stood on.
    @Test("a walk the matcher started where its trail resumed reached the point it resumed on")
    func fromTheMatchedResumption() async throws {
        let trail = Self.piece([1000, 1025, 1050], longitude: 11.0)
            + Self.piece([1850, 1400, 1350], longitude: 11.05, resumes: true)
        let profile = RouteProfile(route: trail)
        let start = try #require(profile.nearestPoint(
            to: CLLocationCoordinate2D(latitude: 46.99995, longitude: 11.05)
        ))
        let next = try #require(profile.nearestPoint(
            to: CLLocationCoordinate2D(latitude: 47.0009, longitude: 11.05),
            near: start.distanceAlongRoute
        ))
        #expect(start.distanceAlongRoute == profile.distances[3].nextUp, "just past the join")
        var coverage = TrailWalkCoverage()
        coverage.record(distance: start.distanceAlongRoute)
        coverage.record(distance: next.distanceAlongRoute)
        let library = try await TotalsFixture.library(along: trail, walking: coverage.intervals)

        #expect(library.totals.highest?.outing.highestMeters == 1850, "where it set off, not the next point's 1,400 m")
    }

    /// A GPX file whose middle `<trkseg>` holds one point: paused on both
    /// sides, so no leg was walked to or from it, and a walk over the join
    /// passed it only on the axis.
    @Test("a walk across a lone point between two pauses did not reach its height")
    func acrossALonePoint() async throws {
        let trail = Self.piece([1100, 1200, 1300], longitude: 11.0)
            + Self.piece([2500], longitude: 11.05, resumes: true)
            + Self.piece([1250, 1150, 1050], longitude: 11.1, resumes: true)
        let profile = RouteProfile(route: trail)
        #expect(profile.trailRuns.loneFixes == [3])
        let library = try await TotalsFixture.library(
            along: trail,
            walking: [profile.distances[1], profile.distances[5]]
        )

        #expect(library.totals.highest?.outing.highestMeters == 1300, "not the lone point's 2,500 m")
    }
}
