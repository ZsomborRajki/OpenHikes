//
//  RouteReviewTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Route review sections")
struct RouteReviewTests {
    // MARK: Fixtures

    private let point = FixtureFix(elevation: 600, climbs: true)

    /// Fixes about 7.5 m east of a straight trail: near enough to be snapped to
    /// it, and far enough off to count as moved.
    private func snappedFixture() -> (
        result: TrailMatchResult,
        points: [RecordingPoint]
    ) {
        let graph = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6306, 12.8600),
            ],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Ridge Path")]
        )
        let points = [
            point(47.6300, 12.86010, at: 0),
            point(47.6302, 12.86010, at: 10),
            point(47.6304, 12.86010, at: 20),
        ]
        return (
            TrailMatcher.match(points: points, graph: graph),
            points
        )
    }

    /// Two plausible ways through one sparse gap.
    private func ambiguousFixture() -> (
        result: TrailMatchResult,
        points: [RecordingPoint]
    ) {
        let points = [
            point(47.6300, 12.8600, at: 0, accuracy: 5),
            point(47.6300, 12.8640, at: 720, accuracy: 5),
        ]
        return (
            TrailMatcher.match(points: points, graph: .fork),
            points
        )
    }
}

// MARK: - Section building

extension RouteReviewTests {
    @Test("a snapped run becomes one reviewable section")
    func snappedLegsCollapseIntoOneSection() throws {
        let fixture = snappedFixture()

        let sections = RouteReviewSection.sections(in: fixture.result)

        #expect(sections.count == 1)
        let section = try #require(sections.first)
        #expect(section.kind == .snapped)
        #expect(section.legIndices == [0, 1])
        #expect(section.trailName == "Ridge Path")
        #expect(section.defaultChoice == .matched)
        #expect(try kept(fixture).assembly.checks.map(\.availableChoices) == [[.matched, .gps]])
        #expect(fixture.result.points(resolving: choosing(.gps, for: section)) == fixture.points)
    }

    @Test("an ambiguous leg stays its own section with its alternatives")
    func ambiguousLegBecomesItsOwnSection() throws {
        let fixture = ambiguousFixture()

        let sections = RouteReviewSection.sections(in: fixture.result)

        #expect(sections.count == 1)
        let section = try #require(sections.first)
        #expect(section.kind == .ambiguous)
        #expect(section.alternatives.count >= 2)
        #expect(section.defaultChoice == .gps)
        #expect(try kept(fixture).assembly.checks.map(\.availableChoices)
            == [[.gps] + section.alternatives.map { .alternative($0.id) }])
    }

    @Test("legs the matcher left alone are not offered as a choice")
    func unmatchedLegsProduceNoSection() {
        let points = [
            point(47.6300, 12.8600, at: 0),
            point(47.6302, 12.8600, at: 10),
        ]

        let result = TrailMatcher.match(points: points, graph: .empty)

        #expect(result.legs.isEmpty)
        #expect(RouteReviewSection.sections(in: result).isEmpty)
    }

    @Test("both answers to a snapped stretch cover the same ground")
    func bothAnswersAreAsLong() throws {
        let fixture = snappedFixture()

        let section = try #require(
            RouteReviewSection.sections(in: fixture.result).first
        )

        let matched = length(of: fixture.result.points(resolving: choosing(.matched, for: section)))
        let recorded = length(of: fixture.result.points(resolving: choosing(.gps, for: section)))

        #expect(matched > 0)
        #expect(recorded > 0)
        // The recorded line runs parallel to the trail.
        #expect(matched.isApproximatelyEqual(to: recorded, absoluteTolerance: 1))
    }

    private func choosing(_ choice: TrailRouteChoice, for section: RouteReviewSection) -> [Int: TrailRouteChoice] {
        Dictionary(uniqueKeysWithValues: section.legIndices.map { ($0, choice) })
    }

    private func length(of points: [RecordingPoint]) -> Double {
        RouteGeometry.lengthMeters(of: points.map(\.coordinate))
    }
}

// MARK: - Kept with the hike

/// What Stop keeps of these sections with the hike (``RouteAssembly``), held to
/// the matcher's own answer for each choice.
extension RouteReviewTests {
    private struct Kept {
        var assembly: RouteAssembly
        /// The line Stop saves: every section at its default.
        let saved: [RouteCoordinate]
        let raw: [RouteCoordinate]
    }

    private func kept(_ fixture: (result: TrailMatchResult, points: [RecordingPoint])) throws -> Kept {
        let sections = RouteReviewSection.sections(in: fixture.result)
        let defaults = RouteReviewSection.defaultLegChoices(of: sections)
        return Kept(
            assembly: try #require(RouteAssembly.saved(from: fixture.result, sections: sections)),
            saved: fixture.result.points(resolving: defaults).map(\.routeCoordinate),
            raw: fixture.points.map(\.routeCoordinate)
        )
    }

    private func places(_ route: [RouteCoordinate]) -> [[Double]] {
        route.map { [$0.latitude, $0.longitude] }
    }

    private func places(_ points: [RecordingPoint]) -> [[Double]] {
        points.map { [$0.latitude, $0.longitude] }
    }

    @Test("the stretches kept at Stop rebuild the line Stop saved")
    func theKeptPiecesRebuildTheSavedLine() throws {
        for fixture in [snappedFixture(), ambiguousFixture()] {
            let kept = try kept(fixture)

            #expect(kept.assembly.line(saved: kept.saved, raw: kept.raw).route == kept.saved)
            #expect(kept.assembly.isAsSaved)
            #expect(kept.assembly.uncheckedCount == kept.assembly.checks.count)
        }
    }

    @Test("a confident stretch is saved on the trail, and an ambiguous one as it was recorded")
    func eachStretchIsSavedTheWayThatNeedsNoAnswer() throws {
        let snapped = try #require(try kept(snappedFixture()).assembly.checks.first)
        #expect(snapped.kind == .snapped)
        #expect(snapped.savedChoice == .matched)
        #expect(snapped.trailName == "Ridge Path")
        #expect(snapped.availableChoices == [.matched, .gps])

        let ambiguous = try #require(try kept(ambiguousFixture()).assembly.checks.first)
        #expect(ambiguous.kind == .ambiguous)
        #expect(ambiguous.savedChoice == .gps)
        #expect(ambiguous.alternatives.count >= 2)
        #expect(ambiguous.availableChoices.first == .gps)
    }

    @Test("handing a kept stretch back to GPS gives the fixes the matcher would")
    func gpsOnAKeptStretchIsTheRecordedFixes() throws {
        let fixture = snappedFixture()
        var kept = try kept(fixture)
        let section = try #require(RouteReviewSection.sections(in: fixture.result).first)
        var choices: [Int: TrailRouteChoice] = [:]
        for legIndex in section.legIndices { choices[legIndex] = .gps }

        kept.assembly.checks[0].choice = .gps
        let line = kept.assembly.line(saved: kept.saved, raw: kept.raw)

        #expect(places(line.route) == places(fixture.result.points(resolving: choices)))
        #expect(line.route.allSatisfy { point in
            point.longitude.isApproximatelyEqual(to: 12.86010, absoluteTolerance: 0.000001)
        })
        #expect(line.checkRanges[section.id] == 0...(line.route.count - 1))
    }

    @Test("a leg nobody reviewed keeps the matcher's own geometry")
    func unreviewedLegsKeepMatchedGeometry() {
        let fixture = snappedFixture()

        let resolved = fixture.result.points(resolving: [:])

        #expect(resolved == fixture.result.points)
    }

    @Test("an alternative kept with the hike is the route the matcher offered")
    func aKeptAlternativeIsTheMatchersRoute() throws {
        let fixture = ambiguousFixture()
        var kept = try kept(fixture)
        let section = try #require(RouteReviewSection.sections(in: fixture.result).first)
        let alternative = try #require(section.alternatives.first)
        var choices: [Int: TrailRouteChoice] = [:]
        for legIndex in section.legIndices { choices[legIndex] = .alternative(alternative.id) }

        kept.assembly.checks[0].choice = .alternative(alternative.id)
        let line = kept.assembly.line(saved: kept.saved, raw: kept.raw)

        #expect(places(line.route) == places(fixture.result.points(resolving: choices)))
        #expect(line.route.count > fixture.points.count)
        #expect(kept.assembly.checks[0].alternatives.first?.trailNames == alternative.trailNames)

        kept.assembly.checks[0].choice = .gps
        #expect(kept.assembly.line(saved: kept.saved, raw: kept.raw).route == kept.saved, "and back again")
    }

    @Test("a recording the matcher left alone keeps nothing")
    func nothingIsKeptWithoutASection() {
        let fixture = snappedFixture()

        #expect(RouteAssembly.saved(from: fixture.result, sections: []) == nil)
    }

    /// Ambiguous stretches share one budget for the routes they offer, so a long
    /// recording's later ones can be left with none.
    @Test("an ambiguous stretch whose routes did not fit is kept as it was recorded, and not asked about")
    func anAmbiguousStretchWithNoRoutesIsNoQuestion() {
        let fixture = ambiguousFixture()
        let sections = RouteReviewSection.sections(in: fixture.result)
        #expect(sections.map(\.kind) == [.ambiguous])

        #expect(RouteAssembly.saved(from: fixture.result, sections: sections, alternativeBudget: 0) == nil)

        // Made kept ground, it is joined to the ground either side, whether it
        // shares a point with it or begins at the next.
        let shared: [RouteAssembly.Piece] = [.kept(0...3), .check(7), .kept(6...10)]
        #expect(RouteAssembly.keeping(3...6, inPlaceOf: 7, in: shared) == [.kept(0...10)])
        let apart: [RouteAssembly.Piece] = [.kept(0...3), .check(7), .kept(7...10), .check(8)]
        #expect(RouteAssembly.keeping(4...6, inPlaceOf: 7, in: apart) == [.kept(0...10), .check(8)])
    }
}

// MARK: - UI automation fixture

extension RouteReviewTests {
    /// The UI tests expect a section from this walk. Asserted here too, where a
    /// fixture that stops snapping is named as the cause.
    @Test("the bundled UI-test graph produces a section to review")
    func bundledGraphFixtureIsReviewable() throws {
        let provider = try #require(
            BundledTrailGraphProvider(
                fixtureName: UITestRecordingFixture.trailGraphName
            )
        )
        let points = UITestRecordingFixture.coordinates.enumerated().map { fix in
            point(
                fix.element.latitude,
                fix.element.longitude,
                at: TimeInterval(fix.offset) * 5,
                accuracy: 5
            )
        }
        let graph = try #require(
            provider.cachedGraph(covering: points.map(\.coordinate))
        )

        let result = TrailMatcher.match(points: points, graph: graph)
        let sections = RouteReviewSection.sections(in: result)

        #expect(RouteReviewSection.pointsMoved(result.points, from: points))
        #expect(sections.count == 1)
        #expect(sections.first?.kind == .snapped)
        #expect(sections.first?.trailName == "Thumsee Ridge Path")
    }

    @Test("the twin-path fixture produces two sections to review")
    func twinPathFixtureProducesTwoSections() throws {
        let provider = try #require(
            BundledTrailGraphProvider(
                fixtureName: UITestMultiSectionFixture.trailGraphName
            )
        )
        let points = UITestMultiSectionFixture.coordinates.enumerated().map { fix in
            point(
                fix.element.latitude,
                fix.element.longitude,
                at: TimeInterval(fix.offset) * 5,
                accuracy: 5
            )
        }
        let graph = try #require(
            provider.cachedGraph(covering: points.map(\.coordinate))
        )

        let result = TrailMatcher.match(points: points, graph: graph)
        let sections = RouteReviewSection.sections(in: result)

        #expect(RouteReviewSection.pointsMoved(result.points, from: points))
        #expect(sections.count == 2)
        #expect(sections.allSatisfy { section in section.kind == .snapped })
        #expect(sections.first?.trailName == "Thumsee Ridge Path")
        #expect(sections.last?.trailName == "Seehaus Link")
    }
}

/// The route the UI tests walk. `OpenHikesUITests/UITestSupport.swift` has the
/// same numbers, because the UI bundle cannot import the app: change both.
enum UITestRecordingFixture {
    static let trailGraphName = "ThumseeRidgePath"
    /// East of the bundled trail, which runs due north along one longitude.
    static let longitude = 12.83180
    static let startLatitude = 47.71840
    static let middleLatitude = 47.71860
    static let endLatitude = 47.71880
    static var coordinates: [CLLocationCoordinate2D] {
        [startLatitude, middleLatitude, endLatitude].map { latitude in
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }
}

/// The longer walk, saved with two sections to check, and written twice as the
/// one above is.
///
/// Its two trails are 255 m apart. The seven fixes in the middle are past the
/// matcher's 50 m search radius from both, so the matcher leaves the 133 m
/// between them alone, which is enough to end the first section
/// (``RouteReviewSection/absorbedUnmovedDistanceMeters``).
enum UITestMultiSectionFixture {
    static let trailGraphName = "ThumseeTwinPaths"
    static let longitude = 12.83180
    static let startLatitude = 47.71840
    /// 22 m, which at UI automation's four seconds a fix is still a pace
    /// ``RecordingFixPolicy`` accepts.
    static let latitudeStep = 0.0002
    static let fixCount = 17

    static var coordinates: [CLLocationCoordinate2D] {
        (0..<fixCount).map { index in
            CLLocationCoordinate2D(
                latitude: startLatitude + latitudeStep * Double(index),
                longitude: longitude
            )
        }
    }
}

// MARK: - Unobserved stretches

extension RouteReviewTests {
    /// A trail that connects two fixes a quarter of an hour apart.
    private func gapFixture() -> (
        result: TrailMatchResult,
        points: [RecordingPoint]
    ) {
        let start = 47.6300
        let end = 47.6320
        let trail = 12.8600
        let walked = 12.86010
        let graph = TrailGraph(
            points: [1: (start, trail), 2: (end, trail)],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Ridge Path")]
        )
        let points = [
            point(start, walked, at: 0, accuracy: 5),
            point(end, walked, at: 900, accuracy: 5),
        ]
        return (TrailMatcher.match(points: points, graph: graph), points)
    }

    @Test("an unobserved stretch is reviewed as its own gap section")
    func gapLegBecomesItsOwnSection() throws {
        let fixture = gapFixture()

        let sections = RouteReviewSection.sections(in: fixture.result)

        #expect(sections.count == 1)
        let section = try #require(sections.first)
        #expect(section.kind == .gap)
        #expect(section.unobservedDuration == 900)
        #expect(section.isBridged)
        #expect(section.defaultChoice == .matched)
        #expect(try kept(fixture).assembly.checks.map(\.availableChoices) == [[.matched, .gps]])
    }

    @Test("a gap nothing could bridge offers only the straight line")
    func unbridgedGapOffersOnlyGPS() {
        let points = [
            point(47.6300, 12.8600, at: 0, accuracy: 5),
            point(47.7300, 12.8600, at: 7200, accuracy: 5),
        ]

        let result = TrailMatcher.match(points: points, graph: .empty)
        // With no graph the matcher hands the fixes back and builds no leg.
        #expect(result.legs.isEmpty)
        #expect(RouteReviewSection.sections(in: result).isEmpty)
    }

    @Test("a gap is never folded into a neighbouring snapped run")
    func gapIsNotAbsorbedByASnappedRun() throws {
        let graph = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6306, 12.8600),
                3: (47.6330, 12.8600),
                4: (47.6336, 12.8600),
            ],
            ways: [FixtureWay(id: 10, through: [1, 2, 3, 4], name: "Ridge Path")]
        )
        let points = [
            point(47.6300, 12.86010, at: 0, accuracy: 5),
            point(47.6302, 12.86010, at: 10, accuracy: 5),
            // A quarter of an hour of nothing, and then further up the trail.
            point(47.6330, 12.86010, at: 910, accuracy: 5),
            point(47.6332, 12.86010, at: 920, accuracy: 5),
        ]

        let result = TrailMatcher.match(points: points, graph: graph)
        let sections = RouteReviewSection.sections(in: result)

        let unobserved = sections.filter { $0.legIndices.contains(1) }
        #expect(unobserved.count == 1)
        let section = try #require(unobserved.first)
        #expect(section.legIndices == [1])
        #expect(section.unobservedDuration == 900)
        #expect(section.kind != .snapped)
    }

    @Test("a gap the matcher could not decide is reviewed as an ambiguity")
    func ambiguousGapKeepsItsUnobservedDuration() throws {
        let fixture = ambiguousFixture()

        let section = try #require(
            RouteReviewSection.sections(in: fixture.result).first
        )

        // Two mapped routes to choose from are more use than word of a gap,
        // and the silence is reported beside them.
        #expect(section.kind == .ambiguous)
        #expect(section.unobservedDuration == 720)
        #expect(section.alternatives.count >= 2)
    }
}
