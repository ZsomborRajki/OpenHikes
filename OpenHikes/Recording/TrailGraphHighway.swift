//
//  TrailGraphHighway.swift
//  OpenHikes
//
//  Which OpenStreetMap ways the trail graph downloads, and which of the two
//  kinds of question each may answer.
//
//  A recording is matched to trails alone, because snapping a trace onto the
//  lane beside the path is worse than leaving it. The trail maker needs the
//  roads too: over the Königssee, trails alone are 192 separate pieces, the
//  largest a quarter of the nodes, and with the roads below 99.4% of the nodes
//  are in one. So the graph carries both, and ``TrailMatcherGraphIndex``
//  decides per question.

import Foundation

nonisolated enum TrailGraphHighway {
    /// What a hiker follows: everything a recording is matched against.
    static let trails: Set<String> = [
        "path", "footway", "track", "bridleway", "steps", "cycleway",
        "via_ferrata",
    ]

    /// Roads a drawn leg may use to join one trail to another, and how much
    /// dearer a metre of each is than a metre of trail.
    ///
    /// At 1.5, a path up to half as long again is still preferred to a
    /// residential street. The bigger roads cost enough that a route follows
    /// one only where nothing else goes. Motorways and trunk roads are left
    /// out: a hiker cannot use the first and should not be sent along the
    /// second.
    static let connectorCosts: [String: Double] = [
        "pedestrian": asTrail,
        "living_street": lane,
        "service": lane,
        "residential": street,
        "unclassified": street,
        "road": street,
        "tertiary": throughRoad,
        "tertiary_link": throughRoad,
        "secondary": mainRoad,
        "secondary_link": mainRoad,
        "primary": majorRoad,
        "primary_link": majorRoad,
    ]

    // The tiers above, lightest first.
    private static let asTrail = 1.0
    private static let lane = 1.2
    private static let street = 1.5
    private static let throughRoad = 2.0
    private static let mainRoad = 3.0
    private static let majorRoad = 4.0

    /// Every `highway` value the graph keeps, in the order the query names
    /// them.
    static let all: [String] = trails.union(connectorCosts.keys).sorted()

    /// Whether a way tagged `highway` is a trail. `nil` counts as one: see
    /// ``TrailGraphEdge/highway``.
    static func isTrail(_ highway: String?) -> Bool {
        highway.map(trails.contains) ?? true
    }

    /// What a metre of this way costs a drawn leg, relative to a metre of
    /// trail.
    static func walkingCost(of highway: String?) -> Double {
        highway.flatMap { connectorCosts[$0] } ?? 1
    }
}
