//
//  RouteShade.swift
//  OpenHikes
//
//  The one scale the selected hike's line is colored on, by difficulty grade or
//  by steepness (``RouteColoring``), so the key does not change when the mode
//  does. The Difficulty section draws its bar in it too, through
//  ``TrailDifficulty/shade``.
//

import OpenHikesShared
import SwiftUI

/// One step of the route color scale. The raw value is the step, easiest at
/// zero. The cases are declared alphabetically, and ``scale`` has the order.
nonisolated enum RouteShade: Int, CaseIterable, Comparable, Sendable {
    case easiest = 0
    case easy = 1
    case hard = 3
    case harder = 4
    case hardest = 5
    case moderate = 2

    static let scale: [Self] = [.easiest, .easy, .moderate, .hard, .harder, .hardest]

    private static let burgundy = Color(hex: "#800021") ?? .red
    /// A touch off pure black, which reads as a hole in the map.
    private static let black = Color(hex: "#141417") ?? .black

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Warm colors climbing to dark ones, with no hue the map uses for something
    /// else. The two darkest are fixed and not adaptive, because a black stretch
    /// is black in dark mode too.
    var color: Color {
        switch self {
        case .easiest: .green
        case .easy: .yellow
        case .moderate: .orange
        case .hard: .red
        case .harder: Self.burgundy
        case .hardest: Self.black
        }
    }
}
