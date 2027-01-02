//
//  SeededCuratedTrailSource.swift
//  OpenHikes
//
//  Two waymarked routes that nobody fetched: the curated half of
//  ``SeededCommunityTransport``, for a launch that names
//  `--ui-test-community=curated`. Only the network is faked; the merge, the
//  facts, the outline and the import are the app's own.
//
//  - **A loop with a waymark and both ends named**, which draws every row of
//    *On the Trail*.
//  - **A point-to-point with almost nothing on it.** With no `roundtrip` tag
//    its shape comes from the line's ends, and the section shrinks to one row.
//
//  The names read as ordinary Bavarian trails because the App Store frame of
//  the nearby list shows them, and the ids belong to no OpenStreetMap relation.
//
//  Both stand about eight kilometers from ``UITestFixture``'s trailhead, inside
//  the smallest search there is. A merged answer is nearest first, so both sort
//  behind the three seeded published hikes, and the second is past the fold of
//  a sheet at its middle detent: see
//  ``XCTestCase/awaitCommunityAnswer(_:in:)``.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import Synchronization

#if DEBUG

nonisolated struct SeededCuratedTrailSource: CuratedTrailSourcing {
    /// The two this source answers with: the pair below, or the showcase's, in
    /// `SeededCommunityShowcase.swift`.
    let served: [CuratedTrail]

    /// Whether only the first nearby search is answered, and every later one
    /// refused.
    let answersOnce: Bool

    init(showcase: Bool = false, answersOnce: Bool = false) {
        served = showcase ? Self.showcaseTrails : Self.seededTrails
        self.answersOnce = answersOnce
    }

    /// Whether a source that ``answersOnce`` has. Static, because the source is
    /// a struct copied by what holds it.
    private static let hasAnswered = Mutex(false)

    private static let baseLatitude = 47.6500
    private static let baseLongitude = 12.8700
    /// Relation ids no real relation has. Not private, because
    /// ``SeededCommunityTransport`` hangs a contributed set of photographs on
    /// this route.
    static let loopRelationID: Int64 = 4_811_001
    private static let openRelationID: Int64 = 4_811_002
    /// About 670 m of latitude, which makes the loop about 2.6 km and the open
    /// route about 4. At a tenth of this the rows read "350 m", and the map
    /// framed itself inside one flat green forest tile.
    private static let step = 0.006
    /// Multiples of ``step``, so that the two ends are too far apart to read as
    /// a loop.
    private static let openRouteSpacing: [(Double, Double)] = [
        (0, 0), (2, 1), (4, 2), (6, 3),
    ]

    func listings(near area: CommunitySearchArea, limit: Int) throws -> CuratedListing {
        if answersOnce {
            let isRefused = Self.hasAnswered.withLock { answered in
                defer { answered = true }
                return answered
            }
            if isRefused { throw URLError(.notConnectedToInternet) }
        }
        // The area is ignored, or a scenario's rows would depend on where the
        // simulator's map settled.
        return CuratedListing(trails: Array(served.prefix(max(0, limit))))
    }

    /// By name, wherever the map is.
    func trails(matching query: String, near area: CommunitySearchArea?, limit: Int) -> CuratedListing {
        CuratedListing(trails: served.named(query, limit: limit))
    }

    func remember(_ trails: ArraySlice<CuratedTrail>) {
        // Every fixture is held for the life of this source.
    }

    func trail(of relationID: Int64, at coordinate: CLLocationCoordinate2D) -> CuratedTrail? {
        served.first { $0.relationID == relationID }
    }
}

// MARK: - The two routes

private extension SeededCuratedTrailSource {
    static let seededTrails: [CuratedTrail] = [loop, ridge]

    static var loop: CuratedTrail {
        // Closes exactly, so that `roundtrip=yes` and the geometry agree.
        let points = [
            (0.0, 0.0), (step, 0.0), (step, step), (0.0, step), (0.0, 0.0),
        ]
        return trail(
            relationID: loopRelationID,
            name: "Lattenberg Rundweg",
            tags: [
                "name": "Lattenberg Rundweg",
                "route": "hiking",
                "network": "lwn",
                "ref": "7",
                "osmc:symbol": "red:red:white_bar:7:black",
                "roundtrip": "yes",
                "from": "Schwarzbachwacht",
                "to": "Schwarzbachwacht",
                "via": "Steinerne Agnes",
                "operator": "Deutscher Alpenverein",
                "website": "https://example.org/lattenberg-rundweg",
                "description": "Schwarzbachwacht - Steinerne Agnes - Schwarzbachwacht",
            ],
            offsets: points
        )
    }

    /// No `roundtrip` tag and no waymark.
    static var ridge: CuratedTrail {
        let points = openRouteSpacing.map { (step * $0.0, step * $0.1) }
        return trail(
            relationID: openRelationID,
            name: "Schwarzbach Steig",
            tags: [
                "name": "Schwarzbach Steig",
                "route": "hiking",
                "network": "lwn",
            ],
            offsets: points
        )
    }

    static func trail(
        relationID: Int64,
        name: String,
        tags: [String: String],
        offsets: [(Double, Double)]
    ) -> CuratedTrail {
        let route = offsets.map { offset in
            RouteCoordinate(
                latitude: baseLatitude + offset.0,
                longitude: baseLongitude + offset.1
            )
        }
        return CuratedTrail(
            relationID: relationID,
            name: name,
            tags: tags,
            box: box(enclosing: route) ?? GridBox(
                south: baseLatitude,
                west: baseLongitude,
                north: baseLatitude,
                east: baseLongitude
            ),
            route: route
        )
    }
}

nonisolated extension [CuratedTrail] {
    /// The trails whose name answers `query` by ``HikeNameMatch``'s rule, the
    /// one the squares are matched by, in their own order and no more than
    /// `limit` of them.
    func named(_ query: String, limit: Int) -> [CuratedTrail] {
        let locale = Locale.current
        let queryKey = HikeNameMatch.key(query.trimmingCharacters(in: .whitespacesAndNewlines), locale: locale)
        guard !queryKey.isEmpty, limit > 0 else { return [] }
        let matching = filter { trail in
            HikeNameMatch.rank(nameKey: HikeNameMatch.key(trail.name, locale: locale), queryKey: queryKey) != nil
        }
        return Array(matching.prefix(limit))
    }
}

nonisolated extension SeededCuratedTrailSource {
    /// The box `route` fills, as an Overpass relation's `bounds` would state
    /// it, or `nil` for a route with no points.
    static func box(enclosing route: [RouteCoordinate]) -> GridBox? {
        guard let (south, north) = route.lazy.map(\.latitude).minAndMax(),
              let (west, east) = route.lazy.map(\.longitude).minAndMax() else { return nil }
        return GridBox(south: south, west: west, north: north, east: east)
    }
}

/// Heights for the seeded routes, through the app's own
/// ``CuratedElevationSourcing/filled(_:)`` and ``ElevationChartView``.
nonisolated struct SeededElevationSource: CuratedElevationSourcing {
    /// Enough relief for a scrub to read differently at either end.
    private static let baseMeters = 600.0
    private static let climbMeters = 120.0

    @concurrent
    func heights(at coordinates: [CLLocationCoordinate2D]) async -> [Double] {
        let last = Double(max(coordinates.count - 1, 1))
        return coordinates.indices.map { index in
            Self.baseMeters + Self.climbMeters * sin(Double(index) / last * .pi)
        }
    }
}

#endif
