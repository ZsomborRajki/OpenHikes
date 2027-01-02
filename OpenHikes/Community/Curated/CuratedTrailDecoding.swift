//
//  CuratedTrailDecoding.swift
//  OpenHikes
//
//  Turning what Overpass answers a curated search into rows and lines.
//
//  A `route=hiking` relation is a set of ways, not a path: they come in
//  whatever order they were added, each drawn in whatever direction it was
//  surveyed. So the ways are joined **by matching their ends across the whole
//  set, never in member order**. On the 97 day hikes of one Berchtesgaden box,
//  member order gave a single connected line for 46, and matching ends for 74.
//
//  What survives is the longest connected run alone, because
//  ``CommunityRouteLine`` is one polyline: three runs drawn as one put a
//  straight stroke across a valley the path does not cross. The length shown is
//  measured from exactly that line. A relation whose longest run is too small a
//  share of it is dropped rather than shown short under its full name: see
//  ``CuratedTrailDecoding/minimumConnectedShare``.
//

import CoreLocation
import DequeModule
import Foundation
import OpenHikesData
import OpenHikesShared

/// One hiking route as OpenStreetMap holds it, before it is a listing.
nonisolated struct CuratedTrail: Hashable, Sendable {
    var relationID: Int64
    var name: String
    var tags: [String: String]
    var box: GridBox
    var route: [RouteCoordinate]

    /// Where this route's pin stands: see ``GridBox/centerCoordinate``.
    var coordinate: CLLocationCoordinate2D {
        box.centerCoordinate
    }

    /// The line's length in meters. Only 2% of relations carry a distance tag.
    var distanceMeters: Double {
        route.lengthMeters
    }

    /// What OpenStreetMap says about this route besides its line.
    var facts: CuratedTrailFacts {
        CuratedTrailFacts(tags: tags, route: route)
    }
}

nonisolated enum CuratedTrailDecoding {
    /// The smallest share of a relation's assembled length that its longest
    /// connected run may be for the route to be offered. On the measured box
    /// 0.6 keeps 92 of 97, 0.8 costs another five, and 0.5 admits a route that
    /// is mostly missing.
    static let minimumConnectedShare: Double = 0.6

    /// How two way ends are matched: exactly, at seven decimal places, about a
    /// centimeter. Ways of a relation share OpenStreetMap nodes, and Overpass
    /// writes a shared node the same on both. Matching within 30 meters instead
    /// assembled 75 routes against 74, and has to scan every way left where
    /// this is a dictionary lookup.
    static let coordinatePlaces: Double = 1e7

    /// The member roles that are the route itself. A relation also holds its
    /// `alternative`, its `approach` and its `excursion`: matching ends would
    /// follow one of those, and disconnected ones count against
    /// ``minimumConnectedShare``.
    ///
    /// An allowlist, because the names for what hangs off a route are
    /// open-ended. Empty is nearly all of them, `forward` and `backward` are
    /// the one-way halves of a split, and `main` is empty spelled out.
    static let mainRoles: Set<String> = ["", "forward", "backward", "main"]
}

// MARK: - Area searches

nonisolated extension CuratedTrailDecoding {
    static func trails(fromListingWithLines data: Data) throws -> [CuratedTrail] {
        let response = try OverpassRequest.decode(Response.self, from: data)
        return response.elements.compactMap(offered)
    }

    /// `element` as a row with its line, or `nil` when it is not one to offer.
    /// Used for a small search's Overpass answer and for a pre-built square
    /// (``drawn(_:limit:)``).
    static func offered(_ element: Element) -> CuratedTrail? {
        guard element.type == "relation",
              let box = element.bounds?.box,
              box.isDayHike
        else { return nil }
        return drawn(element)
    }
}

// MARK: - Opening a route

nonisolated extension CuratedTrailDecoding {
    /// Each relation in an `out geom` response, complete, keyed by relation id.
    /// One that cannot be assembled into a line is absent.
    ///
    /// The day-hike filter is not applied: it decides what a listing offers,
    /// and by now the hiker has chosen the route.
    static func trails(fromGeometry data: Data) throws -> [Int64: CuratedTrail] {
        let response = try OverpassRequest.decode(Response.self, from: data)
        var trails: [Int64: CuratedTrail] = [:]
        for element in response.elements where element.type == "relation" {
            guard let trail = drawn(element) else { continue }
            trails[element.id] = trail
        }
        return trails
    }

    /// `element` as a route with its line, or `nil` when it has no usable name
    /// or box, or no line (``assemble(_:)``).
    static func drawn(_ element: Element) -> CuratedTrail? {
        guard let box = element.bounds?.box,
              let name = BoundedText.bounded(element.tags["name"], to: .title)
        else { return nil }
        let line = assemble(routeWays(of: element))
        guard line.count > 1 else { return nil }
        return CuratedTrail(
            relationID: element.id,
            name: name,
            tags: element.tags,
            box: box,
            route: line.map(RouteCoordinate.init)
        )
    }

    /// The member ways of `element` that make up the route itself: see
    /// ``mainRoles``. Every way when no member carries a main role, because a
    /// region tagged by another convention would otherwise lose its lines.
    static func routeWays(of element: Element) -> [[CLLocationCoordinate2D]] {
        let ways = element.members.filter { $0.type == "way" }
        let main = ways.filter { mainRoles.contains($0.role) }
        return (main.isEmpty ? ways : main)
            .map { member in
                member.geometry.compactMap { point -> CLLocationCoordinate2D? in
                    guard Mercator.isRepresentable(
                        latitude: point.lat,
                        longitude: point.lon
                    ) else { return nil }
                    return CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon)
                }
            }
            .filter { $0.count > 1 }
    }

    /// The longest connected run through `ways`, or empty when no run is a
    /// large enough share of the whole.
    ///
    /// Ends are looked up in a dictionary and a run grows at both ends
    /// (``grow(from:ways:endsByKey:leavingReturns:used:)``), so neither the
    /// order of the ways nor the length of the line so far makes a way cost
    /// more.
    static func assemble(
        _ ways: [[CLLocationCoordinate2D]]
    ) -> [CLLocationCoordinate2D] {
        var endsByKey: [Endpoint: [Int]] = [:]
        for (index, way) in ways.enumerated() {
            guard let first = way.first, let last = way.last else { continue }
            endsByKey[Endpoint(first), default: []].append(index)
            endsByKey[Endpoint(last), default: []].append(index)
        }

        guard var best = longestRun(of: ways, endsByKey: endsByKey, leavingReturns: false) else { return [] }
        // A run that left ways out may have turned back along the other half of
        // a split. A loop with a spur off it joins up the same way, so a line
        // that closes and is enough to offer is kept, and otherwise the longer
        // one is.
        if best.share < 1, !(best.run.isClosed && best.share >= minimumConnectedShare),
           let onward = longestRun(of: ways, endsByKey: endsByKey, leavingReturns: true),
           onward.meters > best.meters {
            best = onward
        }
        guard best.share >= minimumConnectedShare else { return [] }
        return best.run.isAgainstListing ? best.run.points.reversed() : best.run.points
    }
}

// MARK: - Growing one run

nonisolated private extension CuratedTrailDecoding {
    /// A way end, rounded so that two ways sharing a node hash alike.
    struct Endpoint: Hashable {
        let latitude: Int64
        let longitude: Int64

        init(_ coordinate: CLLocationCoordinate2D) {
            latitude = Int64((coordinate.latitude * coordinatePlaces).rounded())
            longitude = Int64((coordinate.longitude * coordinatePlaces).rounded())
        }
    }

    /// Ways joined end to end.
    struct Run {
        let points: [CLLocationCoordinate2D]
        /// Where each way stands in the relation's list, in line order.
        let members: [Int]

        var isClosed: Bool {
            points.first.map(Endpoint.init) == points.last.map(Endpoint.init)
        }

        /// Whether the line goes from the end of the relation's list to its
        /// start. A route is listed from its start to its end, which says more
        /// than the direction one way was drawn in: of 247 real routes whose
        /// `from` and `to` could be placed, 138 ran from one to the other before
        /// turning and 217 after. Three steps up the list for each one down,
        /// because a list in no order leans either way by chance.
        var isAgainstListing: Bool {
            // A closed line also steps from its last way to its first.
            let order = isClosed ? members + members.prefix(1) : members
            let steps = zip(order, order.dropFirst())
            let up = steps.count(where: >)
            return up > 0 && up >= 3 * steps.count(where: <)
        }
    }

    /// The longest run `ways` make, its length in meters and its share of them
    /// all, or `nil` when they have no length.
    static func longestRun(
        of ways: [[CLLocationCoordinate2D]],
        endsByKey: [Endpoint: [Int]],
        leavingReturns: Bool
    ) -> (run: Run, meters: Double, share: Double)? {
        var used = [Bool](repeating: false, count: ways.count)
        var runs: [Run] = []
        for seed in ways.indices where !used[seed] {
            used[seed] = true
            runs.append(
                grow(from: seed, ways: ways, endsByKey: endsByKey, leavingReturns: leavingReturns, used: &used)
            )
        }
        let lengths = runs.map { RouteGeometry.lengthMeters(of: $0.points) }
        let total = lengths.reduce(0, +)
        guard total > 0, let best = zip(runs, lengths).max(by: { $0.1 < $1.1 }) else { return nil }
        return (run: best.0, meters: best.1, share: best.1 / total)
    }

    /// Extends the way at `seed` at both ends for as long as an unused way
    /// joins on. The seed can be anywhere along the route.
    ///
    /// A `Deque`, because ways can all go on the front, and an array moves the
    /// whole line for each: 8 ms to assemble 499 ways of 201 points listed
    /// backward, against 1.7 ms, in a release build on a Mac.
    ///
    /// - Parameter leavingReturns: Whether a way that leads back onto the run is
    ///   taken only where no other joins.
    static func grow(
        from seed: Int,
        ways: [[CLLocationCoordinate2D]],
        endsByKey: [Endpoint: [Int]],
        leavingReturns: Bool,
        used: inout [Bool]
    ) -> Run {
        var run = Deque(ways[seed])
        var members: Deque = [seed]
        var passed: Set<Endpoint> = []
        if leavingReturns, let first = run.first, let last = run.last {
            passed = [Endpoint(first), Endpoint(last)]
        }
        var growing = true
        while growing {
            growing = false
            if let tail = run.last,
               let index = take(at: Endpoint(tail), ways: ways, endsByKey: endsByKey, passed: passed, used: &used) {
                let next = ways[index]
                // Turned so that the joining end comes first, and without
                // that point, which the run already has.
                let oriented = Endpoint(next.last ?? tail) == Endpoint(tail)
                    ? Array(next.reversed())
                    : next
                run.append(contentsOf: oriented.dropFirst())
                members.append(index)
                if leavingReturns, let end = run.last { passed.insert(Endpoint(end)) }
                growing = true
                continue
            }
            if let head = run.first,
               let index = take(at: Endpoint(head), ways: ways, endsByKey: endsByKey, passed: passed, used: &used) {
                let previous = ways[index]
                let oriented = Endpoint(previous.first ?? head) == Endpoint(head)
                    ? Array(previous.reversed())
                    : previous
                run.prepend(contentsOf: oriented.dropLast())
                members.prepend(index)
                if leavingReturns, let end = run.first { passed.insert(Endpoint(end)) }
                growing = true
            }
        }
        return Run(points: Array(run), members: Array(members))
    }

    /// Claims an unused way touching `endpoint`: the first listed of those that
    /// do not lead to another end in `passed`, or the first when all do.
    static func take(
        at endpoint: Endpoint,
        ways: [[CLLocationCoordinate2D]],
        endsByKey: [Endpoint: [Int]],
        passed: Set<Endpoint>,
        used: inout [Bool]
    ) -> Int? {
        let unused = (endsByKey[endpoint] ?? []).filter { !used[$0] }
        let onward = unused.first { index in
            [ways[index].first, ways[index].last]
                .compactMap { $0.map(Endpoint.init) }
                .allSatisfy { $0 == endpoint || !passed.contains($0) }
        }
        guard let index = onward ?? unused.first else { return nil }
        used[index] = true
        return index
    }
}

// MARK: - The wire format

nonisolated extension CuratedTrailDecoding {
    struct Bounds: Decodable {
        let minlat: Double
        let minlon: Double
        let maxlat: Double
        let maxlon: Double

        var box: GridBox {
            GridBox(south: minlat, west: minlon, north: maxlat, east: maxlon)
        }
    }

    struct GeometryPoint: Decodable {
        let lat: Double
        let lon: Double
    }

    /// A relation member, with the `geometry` that `out geom` puts inline and
    /// the `role` ``CuratedTrailDecoding/mainRoles`` reads.
    struct Member: Decodable {
        let type: String
        let role: String
        let geometry: [GeometryPoint]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
            role = try container.decodeIfPresent(String.self, forKey: .role) ?? ""
            geometry = try container.decodeIfPresent([GeometryPoint].self, forKey: .geometry) ?? []
        }

        enum CodingKeys: String, CodingKey {
            case type = "type"
            case role = "role"
            case geometry = "geometry"
        }
    }

    struct Element: Decodable {
        let type: String
        let id: Int64
        let tags: [String: String]
        let bounds: Bounds?
        let members: [Member]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decode(String.self, forKey: .type)
            id = try container.decode(Int64.self, forKey: .id)
            tags = try container.decodeIfPresent([String: String].self, forKey: .tags) ?? [:]
            bounds = try container.decodeIfPresent(Bounds.self, forKey: .bounds)
            members = try container.decodeIfPresent([Member].self, forKey: .members) ?? []
        }

        enum CodingKeys: String, CodingKey {
            case type = "type"
            case id = "id"
            case tags = "tags"
            case bounds = "bounds"
            case members = "members"
        }
    }

    nonisolated struct Response: OverpassAnswer {
        let elements: [Element]
        /// What the server says about a query it did not finish: see
        /// ``OverpassRequest/decode(_:from:)``.
        let remark: String?
    }
}
