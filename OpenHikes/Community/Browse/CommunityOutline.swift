//
//  CommunityOutline.swift
//  OpenHikes
//
//  A nearby listing's line, as the map draws it and as the listing's row does
//  (``TrailLineTile``). The row's drawing is worked out once, as the outline
//  lands: in a row's body it would be paid for each time the list is drawn.
//

import OpenHikesData

nonisolated struct CommunityOutline: Sendable {
    /// The route as the transport answered it, which is what the map draws.
    let route: [RouteCoordinate]
    /// The same line as the listing's row draws it, or `nil` for a route with
    /// no line in it.
    let sketch: HikeLineSketch?

    init(route: [RouteCoordinate]) {
        self.route = route
        let fitted = HikeLineSketch(route: route)
        sketch = fitted.runs.isEmpty ? nil : fitted
    }

    /// The outlines of the listings `wanted` names among `routes`.
    static func made(of routes: [String: [RouteCoordinate]], among wanted: Set<String>) -> [String: Self] {
        routes.filter { wanted.contains($0.key) }.mapValues { Self(route: $0) }
    }
}
