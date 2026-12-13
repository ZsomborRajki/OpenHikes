//
//  CommunityOutline.swift
//  OpenHikes
//
//  A nearby listing's line, as the two things that draw it hold it: the map,
//  which draws the route, and the listing's row, which draws the same line
//  small on the listing's colour, as a hike's own row does (``TrailLineTile``).
//
//  The row's drawing is worked out here, once, when the outline lands, and
//  never by the row. An outline is at most
//  ``CommunityRouteOutline/maximumPoints`` points, a curated route's thinned
//  to the same budget as a published one's, but fitting and thinning it in a
//  row's body would still be paid again by every row each time the list is
//  drawn.
//
//  Kept with the route rather than in a table of its own beside it, so that
//  wherever an outline is dropped, replaced or filtered its drawing goes with
//  it: ``CommunityBrowser`` holds one table and has one fact to keep true.
//

import OpenHikesData

nonisolated struct CommunityOutline: Sendable {
    /// The route as the transport answered it, which is what the map draws.
    let route: [RouteCoordinate]
    /// The same line as the listing's row draws it, or `nil` for a route
    /// with no line in it: fewer than two points, or none that are valid.
    let sketch: HikeLineSketch?

    init(route: [RouteCoordinate]) {
        self.route = route
        let fitted = HikeLineSketch(route: route)
        sketch = fitted.runs.isEmpty ? nil : fitted
    }

    /// The outlines of the listings `wanted` names among `routes`, each with
    /// its row's drawing: what an answer lands as.
    static func made(of routes: [String: [RouteCoordinate]], among wanted: Set<String>) -> [String: Self] {
        routes.filter { wanted.contains($0.key) }.mapValues { Self(route: $0) }
    }
}
