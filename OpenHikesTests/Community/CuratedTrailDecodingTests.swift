//
//  CuratedTrailDecodingTests.swift
//  OpenHikesTests
//
//  Every fixture is the bytes Overpass would have sent. Each stitching case is
//  a shape the real data holds, built so that only one property explains its
//  answer: a test that only saw a line come back would pass against an
//  assembler that took the first member and stopped.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Curated trail decoding")
struct CuratedTrailDecodingTests {
    // MARK: - The ground these fixtures walk over

    private static func point(_ latitude: Double, _ longitude: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Five places on one meridian above Berchtesgaden, 0.01° or about 1112 m
    /// apart. A run's length is then its number of legs, so its length and its
    /// point count cannot both be right by accident.
    private static let trailhead = point(47.600, 12.860)
    private static let bridge = point(47.610, 12.860)
    private static let meadow = point(47.620, 12.860)
    private static let hut = point(47.630, 12.860)
    private static let summit = point(47.640, 12.860)

    /// A way that touches none of the five above, on its own meridian.
    private static let strandedMeridian = 12.900
    private static let strandedFoot = point(47.600, strandedMeridian)
    private static let strandedHead = point(47.610, strandedMeridian)

    /// And a third piece, so a relation can be broken into three.
    private static let scatteredMeridian = 12.940
    private static let scatteredFoot = point(47.600, scatteredMeridian)
    private static let scatteredHead = point(47.610, scatteredMeridian)

    /// Where the one-point member sits, kilometers from every line above.
    private static let strayLatitude = 47.700

    /// One leg of the chain in meters, on ``RouteGeometry``'s sphere.
    private static let legMeters = 1112.0
    /// In meters. One leg wrong moves a length by 1112.
    private static let lengthTolerance = 5.0
    /// About a decimetre, far finer than any two fixture points are apart.
    private static let coordinateTolerance = 0.000001

    /// Point counts for chains of four, three and two three-point ways, each
    /// sharing one point with the next.
    private static let wholeChainPoints = 9
    private static let threeWayPoints = 7
    private static let twoWayPoints = 5

    // MARK: - The bytes Overpass sends

    private static let relationID: Int64 = 1_001_234
    private static let namelessID: Int64 = 2_002_345
    private static let boundlessID: Int64 = 3_003_456
    private static let longDistanceID: Int64 = 4_004_567

    private static let boxSouth = 47.600
    private static let boxWest = 12.860
    private static let boxNorth = 47.640
    private static let boxEast = 12.870

    /// The tags of a well-mapped Alpine route. `osmc:symbol` is whole, because
    /// `"red"` alone would let a decoder that read the whole field pass.
    private static let fullTags = """
    {
        "route": "hiking",
        "name": "Almbachklamm",
        "ref": "411",
        "network": "lwn",
        "osmc:symbol": "red:red:white_bar:411:black",
        "from": "Marktschellenberg",
        "to": "Ettenberg",
        "operator": "Alpenverein"
    }
    """

    private static let alpineBounds = """
    {"minlat": \(boxSouth), "minlon": \(boxWest), "maxlat": \(boxNorth), "maxlon": \(boxEast)}
    """

    /// One member way as `out geom` writes it. Three points, because an
    /// assembler that joined whole ways and not their ends would still look
    /// right with two. The middle one is on the line between the ends, so a
    /// leg's length stays ``legMeters``.
    private static func way(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> String {
        way(from: start, to: end, role: "")
    }

    /// The same way, under a role.
    private static func way(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        role: String
    ) -> String {
        let middle = point(
            (start.latitude + end.latitude) / 2,
            (start.longitude + end.longitude) / 2
        )
        let geometry = [start, middle, end]
            .map { #"{"lat": \#($0.latitude), "lon": \#($0.longitude)}"# }
            .joined(separator: ", ")
        return #"{"type": "way", "ref": 55500, "role": "\#(role)", "geometry": [\#(geometry)]}"#
    }

    /// A node member has `lat` and `lon` and no `geometry`, so it decodes to
    /// no points.
    private static let guidepostMember = """
    {"type": "node", "ref": 3021789, "role": "guidepost", "lat": 47.6005, "lon": 12.8601}
    """

    /// A member way Overpass answered with a single coordinate.
    private static let strayPointMember = """
    {"type": "way", "ref": 55501, "role": "", "geometry": [{"lat": \(strayLatitude), "lon": 12.95}]}
    """

    /// A member way with no `geometry`, as for one the server could not
    /// resolve.
    private static let geometrylessMember = """
    {"type": "way", "ref": 55502, "role": ""}
    """

    /// One `out geom` answer with one relation, its tags, bounds and
    /// coordinates on the same element.
    private static func geometryResponse(
        members: [String],
        tags: String = fullTags,
        bounds: String = alpineBounds
    ) -> Data {
        Data("""
        {
            "version": 0.6,
                "generator": "Overpass API 0.7.62",
                "elements": [
            {
                "type": "relation",
                    "id": \(relationID),
                        "bounds": \(bounds),
                        "members": [\(members.joined(separator: ", "))],
                        "tags": \(tags)
            }
                ]
        }
        """.utf8)
    }

    /// One `out geom` answer: a route to keep, and three wrong in one way
    /// each. One has no name, one no box, and one a box of 63 km, whose
    /// `distance` tag nothing reads.
    private static let listingResponse = Data("""
    {
        "version": 0.6,
        "generator": "Overpass API 0.7.62",
        "elements": [
        {
            "type": "relation",
                "id": \(relationID),
                "bounds": \(alpineBounds),
                "members": [\(way(from: trailhead, to: summit))],
                "tags": \(fullTags)
        },
        {
            "type": "relation",
                "id": \(namelessID),
                "bounds": \(alpineBounds),
                "members": [\(way(from: trailhead, to: summit))],
                "tags": {"route": "hiking", "network": "lwn", "osmc:symbol": "yellow::yellow_diamond"}
        },
        {
            "type": "relation",
                "id": \(boundlessID),
                "members": [\(way(from: trailhead, to: summit))],
                "tags": {"route": "hiking", "name": "Soleleitungsweg", "network": "lwn"}
        },
        {
            "type": "relation",
                "id": \(longDistanceID),
                "bounds": {"minlat": 47.4, "minlon": 12.4, "maxlat": 47.8, "maxlon": 13.0},
                "members": [\(way(from: trailhead, to: summit))],
                "tags": {"route": "hiking", "name": "Maximiliansweg", "distance": "531 km"}
        }
        ]
    }
    """.utf8)

    /// What `overpass-api.de` (0.7.62.11) answered on 2026-09-17 for a search
    /// it ran out of time on: HTTP 200, valid JSON, and the bad news in a
    /// `remark`.
    ///
    /// A raw literal, so that the `\"` inside the remark stays the two
    /// characters JSON needs.
    private static let timedOutResponse = Data(#"""
    {
        "version": 0.6,
        "generator": "Overpass API 0.7.62.11 87bfad18",
        "elements": [

        ],
    "remark": "runtime error: Query timed out in \"query\" at line 1 after 39 seconds."
    }
    """#.utf8)

    /// The same, with a row in it: what a search that had collected something
    /// before the clock ran out sends.
    private static let partialTimedOutResponse = Data(#"""
    {
        "version": 0.6,
        "generator": "Overpass API 0.7.62.11 87bfad18",
        "elements": [
        {
            "type": "relation",
                "id": \#(relationID),
                "bounds": \#(alpineBounds),
                "members": [\#(way(from: trailhead, to: summit))],
                "tags": \#(fullTags)
        }
        ],
    "remark": "runtime error: Query timed out in \"query\" at line 1 after 39 seconds."
    }
    """#.utf8)

    /// What an overloaded Overpass sends instead of JSON, under HTTP 200.
    private static let overloadedServerPage = Data("""
    <!DOCTYPE html>
    <html><head><title>OSM3S Response</title></head>
    <body><p>Error: runtime error: open64: 0 Success /osm3s_v0.7.62_areas \
    Dispatcher_Client::request_read_and_idx::timeout.</p></body>
    </html>
    """.utf8)

    // MARK: - Reading an assembled line

    /// `route` with its ends in a known order, because these cases are not about
    /// which end a line starts from: `+Chains` is. Every fixture here climbs
    /// north.
    private static func northwards(_ route: [RouteCoordinate]) -> [RouteCoordinate] {
        guard let first = route.first,
              let last = route.last,
              first.latitude > last.latitude
        else { return route }
        return Array(route.reversed())
    }

    private static func isSame(_ point: RouteCoordinate, as coordinate: CLLocationCoordinate2D) -> Bool {
        point.latitude.isApproximatelyEqual(to: coordinate.latitude, absoluteTolerance: coordinateTolerance)
            && point.longitude.isApproximatelyEqual(to: coordinate.longitude, absoluteTolerance: coordinateTolerance)
    }

    private static func isMalformed(_ error: TrailGraphProviderError) -> Bool {
        if case .malformedGraph = error { return true }
        return false
    }

    private static func isAborted(_ error: TrailGraphProviderError) -> Bool {
        if case .aborted = error { return true }
        return false
    }

    // MARK: - Area searches

    @Test("a route with no name is not a row")
    func namelessRouteIsDropped() throws {
        let trails = try CuratedTrailDecoding.trails(fromListingWithLines: Self.listingResponse)

        #expect(!trails.contains { $0.relationID == Self.namelessID })
    }

    @Test("a route with no bounding box is not a row")
    func boundlessRouteIsDropped() throws {
        let trails = try CuratedTrailDecoding.trails(fromListingWithLines: Self.listingResponse)

        #expect(!trails.contains { $0.relationID == Self.boundlessID })
    }

    @Test("a continental path is not a day hike")
    func longDistanceRouteIsDropped() throws {
        let trails = try CuratedTrailDecoding.trails(fromListingWithLines: Self.listingResponse)

        #expect(!trails.contains { $0.relationID == Self.longDistanceID })
    }

    @Test("a day hike decodes with its tags intact")
    func dayHikeDecodesWithItsTags() throws {
        let trails = try CuratedTrailDecoding.trails(fromListingWithLines: Self.listingResponse)
        let trail = try #require(trails.first { $0.relationID == Self.relationID })

        #expect(trails.count == 1, "one of the four relations in that box is a row")
        #expect(trail.name == "Almbachklamm")
        #expect(trail.tags["osmc:symbol"] == "red:red:white_bar:411:black")
        #expect(trail.tags["operator"] == "Alpenverein")
        #expect(trail.facts.waymark?.color == .red, "the first component of osmc:symbol, not the whole field")
        #expect(trail.facts.waymark?.reference == "411")
        #expect(trail.box.south == Self.boxSouth)
        #expect(trail.box.east == Self.boxEast)
        #expect(trail.route.count == 3)
    }

}

// MARK: - Opening a route

/// An extension only for SwiftLint's limit on a type body.
extension CuratedTrailDecodingTests {
    // MARK: - Opening a route: assembling one line

    /// The four ways are one walk on the ground, and no two of them are
    /// adjacent in the response.
    @Test("member ways out of order still assemble into one run")
    func responseOrderIsNotUsable() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.hut, to: Self.summit),
            Self.way(from: Self.trailhead, to: Self.bridge),
            Self.way(from: Self.meadow, to: Self.hut),
            Self.way(from: Self.bridge, to: Self.meadow),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])
        let line = Self.northwards(trail.route)
        let start = try #require(line.first)
        let end = try #require(line.last)

        #expect(line.count == Self.wholeChainPoints, "four three-point ways sharing three points")
        #expect(Self.isSame(start, as: Self.trailhead))
        #expect(Self.isSame(end, as: Self.summit))
        #expect(
            trail.distanceMeters.isApproximatelyEqual(to: Self.legMeters * 4, absoluteTolerance: Self.lengthTolerance)
        )
    }

    /// The middle way ends where the first one ends. Seven points is one run
    /// through all three: an assembler that matched only a way's first point
    /// would be left with two fragments.
    @Test("a way surveyed backwards is flipped, not left behind")
    func aReversedWayIsFlipped() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.trailhead, to: Self.bridge),
            // Drawn downhill, so its end and its neighbour's end are the same
            // point.
            Self.way(from: Self.meadow, to: Self.bridge),
            Self.way(from: Self.meadow, to: Self.hut),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])
        let line = Self.northwards(trail.route)
        let start = try #require(line.first)
        let end = try #require(line.last)

        #expect(line.count == Self.threeWayPoints)
        #expect(Self.isSame(start, as: Self.trailhead))
        #expect(Self.isSame(end, as: Self.hut))
        #expect(
            trail.distanceMeters.isApproximatelyEqual(to: Self.legMeters * 3, absoluteTolerance: Self.lengthTolerance)
        )
    }

    /// The first way is the middle of the route. An assembler that only
    /// extended forward would lose the 2.2 km below the meadow.
    @Test("a run grows from both ends of the way it started at")
    func aRunGrowsBothWays() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.meadow, to: Self.hut),
            Self.way(from: Self.trailhead, to: Self.bridge),
            Self.way(from: Self.hut, to: Self.summit),
            Self.way(from: Self.bridge, to: Self.meadow),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])
        let line = Self.northwards(trail.route)
        let start = try #require(line.first)
        let end = try #require(line.last)

        #expect(line.count == Self.wholeChainPoints)
        #expect(Self.isSame(start, as: Self.trailhead), "the half below the seed is not optional")
        #expect(Self.isSame(end, as: Self.summit))
    }

    /// The stray point is kilometers north of everything else: a run that took
    /// it in would draw a stroke there, which the point count alone would not
    /// show.
    @Test("nodes and members too short to be a line are ignored")
    func nonLineMembersAreIgnored() throws {
        let data = Self.geometryResponse(members: [
            Self.guidepostMember,
            Self.strayPointMember,
            Self.geometrylessMember,
            Self.way(from: Self.trailhead, to: Self.bridge),
            Self.way(from: Self.bridge, to: Self.meadow),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])
        let line = Self.northwards(trail.route)

        #expect(line.count == Self.twoWayPoints, "two ways, and nothing from the other three members")
        #expect(
            !line.contains { point in
                point.latitude.isApproximatelyEqual(to: Self.strayLatitude, absoluteTolerance: Self.coordinateTolerance)
            },
            "a single coordinate is not a line and must not be drawn as one"
        )
        #expect(
            trail.distanceMeters.isApproximatelyEqual(to: Self.legMeters * 2, absoluteTolerance: Self.lengthTolerance)
        )
    }

    // MARK: - Opening a route: what is drawn and what is refused

    /// 3336 m of 4448, a share of 0.75 and over the floor. The length has to
    /// be that of the line that is drawn.
    @Test("a relation with a leftover piece returns its longest run only")
    func onlyTheLongestRunIsDrawn() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.trailhead, to: Self.bridge),
            Self.way(from: Self.bridge, to: Self.meadow),
            Self.way(from: Self.meadow, to: Self.hut),
            Self.way(from: Self.strandedFoot, to: Self.strandedHead),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])
        let line = Self.northwards(trail.route)

        #expect(line.count == Self.threeWayPoints)
        #expect(
            !line.contains { point in
                point.longitude.isApproximatelyEqual(
                    to: Self.strandedMeridian,
                    absoluteTolerance: Self.coordinateTolerance
                )
            },
            "the piece that does not join is left out rather than drawn across the gap"
        )
        #expect(
            trail.distanceMeters.isApproximatelyEqual(to: Self.legMeters * 3, absoluteTolerance: Self.lengthTolerance)
        )
    }

    /// Three pieces, none touching another, so the best is a third of the
    /// route and under the floor. The name, tags and box are those of the
    /// route above, so only the share explains its absence.
    @Test("a relation too fragmented to draw is absent, not shortened")
    func aFragmentedRelationIsDropped() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.trailhead, to: Self.bridge),
            Self.way(from: Self.strandedFoot, to: Self.strandedHead),
            Self.way(from: Self.scatteredFoot, to: Self.scatteredHead),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)

        #expect(trails[Self.relationID] == nil)
        #expect(trails.isEmpty, "a relation this app cannot draw is not in the answer at all")
    }

    /// The pin stands at the box's center, which only the bounds give. The
    /// line's first point is 2.2 km south of it.
    @Test("one out-geom answer carries the tags and the box as well as the line")
    func theGeometryPassIsSelfSufficient() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.trailhead, to: Self.bridge),
            Self.way(from: Self.bridge, to: Self.meadow),
            Self.way(from: Self.meadow, to: Self.hut),
            Self.way(from: Self.hut, to: Self.summit),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])

        #expect(trail.name == "Almbachklamm")
        #expect(trail.tags["network"] == "lwn")
        #expect(trail.box.south == Self.boxSouth)
        #expect(trail.box.north == Self.boxNorth)
        #expect(
            trail.coordinate.latitude == (Self.boxSouth + Self.boxNorth) / 2,
            "the box's centre, not the line's end"
        )
        #expect(trail.facts.waymark?.displayName == "Red waymark 411")
        #expect(trail.facts.journey == "Marktschellenberg to Ettenberg")
        #expect(trail.facts.shape == .pointToPoint, "ends 4.4 km apart, which the geometry answers and no tag does")
        #expect(!trail.route.isEmpty)
    }

    // MARK: - Opening a route: which members are the route

    /// The `alternative` joins the main path at the meadow, so an assembler
    /// that only matched ends would follow it.
    @Test("a variant hanging off the route is not walked into the line")
    func anAlternativeIsNotTheRoute() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.trailhead, to: Self.bridge),
            Self.way(from: Self.bridge, to: Self.meadow),
            Self.way(from: Self.meadow, to: Self.hut),
            // Leaves the route at the meadow and climbs somewhere else.
            Self.way(from: Self.meadow, to: Self.summit, role: "alternative"),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])
        let line = Self.northwards(trail.route)
        let start = try #require(line.first)
        let end = try #require(line.last)

        #expect(line.count == Self.threeWayPoints)
        #expect(Self.isSame(start, as: Self.trailhead))
        #expect(Self.isSame(end, as: Self.hut), "the hut, not the summit the variant reaches")
        #expect(
            trail.distanceMeters.isApproximatelyEqual(to: Self.legMeters * 3, absoluteTolerance: Self.lengthTolerance)
        )
    }

    /// A spur must neither join the line nor count against
    /// ``CuratedTrailDecoding/minimumConnectedShare``.
    @Test("approach spurs do not make a connected route look fragmented")
    func approachesDoNotFragmentTheRoute() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.trailhead, to: Self.bridge),
            Self.way(from: Self.bridge, to: Self.meadow),
            Self.way(from: Self.meadow, to: Self.summit, role: "approach"),
            Self.way(from: Self.hut, to: Self.summit, role: "approach"),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])
        let line = Self.northwards(trail.route)

        #expect(
            Self.isSame(try #require(line.first), as: Self.trailhead),
            "two disconnected approaches used to be two thirds of the measured total"
        )
        #expect(Self.isSame(try #require(line.last), as: Self.meadow))
    }

    @Test("forward and backward are the route, not a branch")
    func directionalRolesAreTheRoute() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.trailhead, to: Self.bridge, role: "forward"),
            Self.way(from: Self.bridge, to: Self.meadow, role: "main"),
            Self.way(from: Self.meadow, to: Self.hut, role: "backward"),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])
        let line = Self.northwards(trail.route)

        #expect(line.count == Self.threeWayPoints)
        #expect(Self.isSame(try #require(line.first), as: Self.trailhead))
        #expect(Self.isSame(try #require(line.last), as: Self.hut))
    }

    /// The halves are a street's two sides, and the route climbs past them.
    @Test("one-way halves are passed once, and the route goes on")
    func oneWayHalvesAreASplit() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.trailhead, to: Self.bridge),
            Self.way(from: Self.bridge, to: Self.meadow, role: "forward"),
            Self.way(from: Self.meadow, to: Self.bridge, role: "backward"),
            Self.way(from: Self.meadow, to: Self.hut),
            Self.way(from: Self.hut, to: Self.summit),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])

        #expect(trail.route.count == Self.wholeChainPoints)
        #expect(Self.isSame(try #require(trail.route.first), as: Self.trailhead))
        #expect(Self.isSame(try #require(trail.route.last), as: Self.summit))
    }

    @Test("a relation with no member in a known role keeps its line")
    func unknownRolesFallBackToEveryWay() throws {
        let data = Self.geometryResponse(members: [
            Self.way(from: Self.trailhead, to: Self.bridge, role: "hauptweg"),
            Self.way(from: Self.bridge, to: Self.meadow, role: "hauptweg"),
            Self.way(from: Self.meadow, to: Self.hut, role: "hauptweg"),
        ])
        let trails = try CuratedTrailDecoding.trails(fromGeometry: data)
        let trail = try #require(trails[Self.relationID])

        #expect(Self.northwards(trail.route).count == Self.threeWayPoints)
        #expect(
            trail.distanceMeters.isApproximatelyEqual(to: Self.legMeters * 3, absoluteTolerance: Self.lengthTolerance)
        )
    }

    // MARK: - What an overloaded server sends

    @Test("a query the server gave up on is not an empty area")
    func aTimedOutQueryIsAnAbort() throws {
        let listing = #expect(throws: TrailGraphProviderError.self) {
            _ = try CuratedTrailDecoding.trails(fromListingWithLines: Self.timedOutResponse)
        }
        let geometry = #expect(throws: TrailGraphProviderError.self) {
            _ = try CuratedTrailDecoding.trails(fromGeometry: Self.timedOutResponse)
        }

        #expect(Self.isAborted(try #require(listing)))
        #expect(Self.isAborted(try #require(geometry)))
    }

    /// The rows are whatever the server had scanned when its time ran out, and
    /// not the trails of the area.
    @Test("a partial answer is refused rather than passed off as the area's")
    func aPartialAnswerIsRefused() throws {
        let error = #expect(throws: TrailGraphProviderError.self) {
            _ = try CuratedTrailDecoding.trails(fromListingWithLines: Self.partialTimedOutResponse)
        }

        #expect(Self.isAborted(try #require(error)))
    }

    @Test("an answer with no remark is an answer")
    func anAnswerWithoutARemarkIsAnAnswer() throws {
        let trails = try CuratedTrailDecoding.trails(fromListingWithLines: Self.listingResponse)

        #expect(!trails.isEmpty)
    }

    @Test("an HTML page from an overloaded server is a malformed graph")
    func anHTMLPageIsAMalformedGraph() throws {
        let listing = #expect(throws: TrailGraphProviderError.self) {
            _ = try CuratedTrailDecoding.trails(fromListingWithLines: Self.overloadedServerPage)
        }
        let geometry = #expect(throws: TrailGraphProviderError.self) {
            _ = try CuratedTrailDecoding.trails(fromGeometry: Self.overloadedServerPage)
        }

        #expect(Self.isMalformed(try #require(listing)))
        #expect(Self.isMalformed(try #require(geometry)))
    }
}
