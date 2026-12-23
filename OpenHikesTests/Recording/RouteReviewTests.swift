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
    private let start = Date(timeIntervalSince1970: 1_750_000_000)

    // MARK: Fixtures

    private func point(
        _ latitude: Double,
        _ longitude: Double,
        at offset: TimeInterval,
        accuracy: Double = 8
    ) -> RecordingPoint {
        RecordingPoint(
            latitude: latitude,
            longitude: longitude,
            timestamp: start.addingTimeInterval(offset),
            horizontalAccuracy: accuracy,
            elevation: 600 + offset / 60
        )
    }

    private func graph(
        nodes: [(Int64, Double, Double)],
        ways: [(Int64, [Int64], String?)]
    ) -> TrailGraph {
        let graphNodes = nodes.map { node in
            TrailGraphNode(
                id: node.0,
                coordinate: CLLocationCoordinate2D(
                    latitude: node.1,
                    longitude: node.2
                )
            )
        }
        let byID = Dictionary(
            uniqueKeysWithValues: graphNodes.map { ($0.id, $0) }
        )
        var edges: [TrailGraphEdge] = []
        for way in ways {
            for index in 0..<(way.1.count - 1) {
                guard let from = byID[way.1[index]],
                      let to = byID[way.1[index + 1]] else { continue }
                edges.append(
                    TrailGraphEdge(
                        id: TrailGraphEdgeID(
                            wayID: way.0,
                            segmentIndex: index
                        ),
                        fromNodeID: from.id,
                        toNodeID: to.id,
                        lengthMeters: RouteGeometry.distanceMeters(
                            from: from.coordinate,
                            to: to.coordinate
                        ),
                        name: way.2,
                        hikingRouteName: nil,
                        sacScale: nil,
                        trailVisibility: nil,
                        access: nil,
                        surface: nil
                    )
                )
            }
        }
        return TrailGraph(nodes: graphNodes, edges: edges)
    }

    /// A straight named trail with fixes recorded ~7.5 m to its east, so every
    /// leg is confidently snapped and therefore reviewable.
    private func snappedFixture() -> (
        result: TrailMatchResult,
        points: [RecordingPoint]
    ) {
        let graph = graph(
            nodes: [
                (1, 47.6300, 12.8600),
                (2, 47.6306, 12.8600),
            ],
            ways: [(10, [1, 2], "Ridge Path")]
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

    /// Two plausible ways through one sparse gap, which is what the matcher
    /// refuses to decide on its own.
    private func ambiguousFixture() -> (
        result: TrailMatchResult,
        points: [RecordingPoint]
    ) {
        let graph = graph(
            nodes: [
                (1, 47.6300, 12.8600),
                (2, 47.6302, 12.8600),
                (3, 47.6340, 12.8600),
                (4, 47.6340, 12.8640),
                (5, 47.6302, 12.8640),
                (6, 47.6300, 12.8640),
                (7, 47.6260, 12.8600),
                (8, 47.6260, 12.8640),
            ],
            ways: [
                (10, [1, 2], "Fork Trail"),
                (11, [2, 3, 4, 5], "North Fork"),
                (12, [2, 7, 8, 5], "South Fork"),
                (13, [5, 6], "Fork Trail"),
            ]
        )
        let points = [
            point(47.6300, 12.8600, at: 0, accuracy: 5),
            point(47.6300, 12.8640, at: 720, accuracy: 5),
        ]
        return (
            TrailMatcher.match(points: points, graph: graph),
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
        // The recorded line is east of the trail but runs parallel to it, so
        // both options cover the same ground to within a metre.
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

/// What Stop keeps of these sections on the saved hike — see
/// ``RouteAssembly`` — held to the matcher's own answer for each choice.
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

    /// The routes offered across ambiguous stretches share one budget, so a
    /// long recording's later stretches can be left with none of theirs.
    @Test("an ambiguous stretch whose routes did not fit is kept as it was recorded, and not asked about")
    func anAmbiguousStretchWithNoRoutesIsNoQuestion() {
        let fixture = ambiguousFixture()
        let sections = RouteReviewSection.sections(in: fixture.result)
        #expect(sections.map(\.kind) == [.ambiguous])

        #expect(RouteAssembly.saved(from: fixture.result, sections: sections, alternativeBudget: 0) == nil)

        // Made kept ground, it is the same points, joined to the ground
        // either side whether it shared their points or not.
        let shared: [RouteAssembly.Piece] = [.kept(0...3), .check(7), .kept(6...10)]
        #expect(RouteAssembly.keeping(3...6, inPlaceOf: 7, in: shared) == [.kept(0...10)])
        let apart: [RouteAssembly.Piece] = [.kept(0...3), .check(7), .kept(7...10), .check(8)]
        #expect(RouteAssembly.keeping(4...6, inPlaceOf: 7, in: apart) == [.kept(0...10), .check(8)])
    }
}

// MARK: - UI automation fixture

extension RouteReviewTests {
    /// The UI test walks a simulated route beside a bundled trail and expects
    /// a section to review. That expectation is arithmetic on the matcher, so
    /// it is checked here — a fixture that stops snapping fails in seconds
    /// instead of as a puzzling simulator failure.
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

    /// The Previous/Next buttons are disabled with one section, so the test
    /// that drives them needs a walk that produces two. Which walk that is, is
    /// arithmetic on the matcher and the run-flushing rule — so it is settled
    /// here, in seconds, rather than by watching a simulator walk for a minute
    /// and guessing at why the buttons stayed grey.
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
        // One section per trail, in the order they were walked — which is what
        // makes "Next" a meaningful thing for the UI test to assert on.
        #expect(sections.first?.trailName == "Thumsee Ridge Path")
        #expect(sections.last?.trailName == "Seehaus Link")
    }
}

/// The route the UI test walks, kept beside the assertion that it still
/// produces a reviewable section. `OpenHikesUITests` holds the same numbers;
/// they are duplicated rather than shared because the UI bundle runs
/// out-of-process and cannot import the app.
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

/// The longer walk behind the review screen's Previous/Next buttons.
///
/// Those buttons only exist when there is more than one section, and one
/// section is all the fixture above can ever produce. Two need a walk that is
/// snapped, then left alone for long enough to close the run
/// (``RouteReviewSection/absorbedUnmovedDistanceMeters``), then snapped again
/// — which is why this is a second graph with two disconnected trails rather
/// than a longer trace over the first.
///
/// The gap is walked, not skipped: the fixes across it are further than the
/// matcher's 50 m candidate radius from either trail, so it has nothing to
/// snap them to and leaves them on the recorded line. That is exactly the
/// "matching agreed with me here" stretch that separates one decision from
/// the next.
enum UITestMultiSectionFixture {
    static let trailGraphName = "ThumseeTwinPaths"
    static let longitude = 12.83180
    static let startLatitude = 47.71840
    /// 22 m at the four-second pace UI automation walks — a believable stride
    /// rather than one ``RecordingFixPolicy`` turns down for implied speed.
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
    /// A named trail that does connect the two fixes, walked with a
    /// quarter-hour of silence in the middle — the shape of a phone that went
    /// into a pack.
    private func gapFixture() -> (
        result: TrailMatchResult,
        points: [RecordingPoint]
    ) {
        let start = 47.6300
        let end = 47.6320
        let trail = 12.8600
        // The fixes sit a few metres east of the trail, as real ones do.
        let walked = 12.86010
        let graph = graph(
            nodes: [(1, start, trail), (2, end, trail)],
            ways: [(10, [1, 2], "Ridge Path")]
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
        // A trail was found, so following it beats a straight line — but the
        // hiker can still say otherwise.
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
        // Nothing to match against, so the matcher reports the leg without
        // producing one — there is no section to review.
        #expect(result.legs.isEmpty)
        #expect(RouteReviewSection.sections(in: result).isEmpty)
    }

    @Test("a gap is never folded into a neighbouring snapped run")
    func gapIsNotAbsorbedByASnappedRun() throws {
        let graph = graph(
            nodes: [
                (1, 47.6300, 12.8600),
                (2, 47.6306, 12.8600),
                (3, 47.6330, 12.8600),
                (4, 47.6336, 12.8600),
            ],
            ways: [(10, [1, 2, 3, 4], "Ridge Path")]
        )
        let points = [
            point(47.6300, 12.86010, at: 0, accuracy: 5),
            point(47.6302, 12.86010, at: 10, accuracy: 5),
            // A quarter hour of nothing, then the walk resumes further up.
            point(47.6330, 12.86010, at: 910, accuracy: 5),
            point(47.6332, 12.86010, at: 920, accuracy: 5),
        ]

        let result = TrailMatcher.match(points: points, graph: graph)
        let sections = RouteReviewSection.sections(in: result)

        let unobserved = sections.filter { $0.legIndices.contains(1) }
        #expect(unobserved.count == 1)
        let section = try #require(unobserved.first)
        // Its own section, holding nothing but the unrecorded leg, and saying
        // how long the recording was silent — whichever kind it ends up being.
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

        // Alternatives win the classification: offering the hiker two mapped
        // routes is strictly more useful than telling them a gap exists, and
        // the silence is reported alongside either way.
        #expect(section.kind == .ambiguous)
        #expect(section.unobservedDuration == 720)
        #expect(section.alternatives.count >= 2)
    }
}
