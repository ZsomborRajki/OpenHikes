//
//  RouteLinePattern.swift
//  OpenHikesData
//
//  How a finished route's line is drawn, chosen per hike alongside the tint and
//  the width. The raw values are stored on ``Hike/routeLinePatternID``, so they
//  never change.
//
//  The dash lengths and the chevron geometry live here because two surfaces
//  draw them, `DirectionalPolylineRenderer` on the map and the picker's
//  swatches, and the swatch has to be a preview of the route.
//
//  A live recording does not read this: its trace is always the same red dashed
//  line.
//

import CoreGraphics
import Foundation

nonisolated public enum RouteLinePattern: String, CaseIterable, Identifiable, Sendable {
    /// Chevrons alone, drawn in the route's own tint since they *are* the
    /// route.
    case arrowheads = "arrowheads"
    case dashed = "dashed"
    /// An unbroken line with chevrons pointing the way the route was walked.
    case directional = "directional"
    /// Round dots: strokes shorter than the line is wide, with round caps.
    case dotted = "dotted"
    case solid = "solid"

    /// What a hike gets when nothing has been chosen.
    public static let `default`: RouteLinePattern = .directional

    /// The order the picker shows them in, plainest first.
    public static let displayOrder: [Self] = [
        .solid, .directional, .dashed, .dotted, .arrowheads,
    ]

    public var id: String { rawValue }

    /// Resolves a persisted id. An unknown one, such as a newer build's, falls
    /// back to the default rather than leaving the route undrawable.
    public init(storedID: String) {
        self = Self(rawValue: storedID) ?? .default
    }

    public var drawsLine: Bool { self != .arrowheads }

    public var drawsChevrons: Bool { self == .directional || self == .arrowheads }

    /// Chevrons drawn in the route's own colour rather than in a shade chosen
    /// to contrast with it.
    public var chevronsUseRouteTint: Bool { self == .arrowheads }

    /// Dash lengths in screen points (stroke, gap) for a line of `width`. Empty
    /// for an unbroken stroke. Both derive from the width, so that a thick line
    /// does not close its own gaps.
    public func dashLengths(forWidth width: Double) -> [Double] {
        let lineWidth = max(width, Self.minimumLineWidth)
        switch self {
        case .solid, .directional, .arrowheads: return []
        case .dashed:
            return [
                max(lineWidth * Self.dashLengthMultiplier, Self.minimumDashLength),
                max(lineWidth * Self.dashGapMultiplier, Self.minimumDashGap),
            ]
        case .dotted:
            // With a round cap each stroke draws as a dot one line-width
            // across, so the gap has to clear that width.
            return [
                Self.dotLength,
                max(lineWidth * Self.dotGapMultiplier, Self.minimumDashGap),
            ]
        }
    }

    /// Butt caps on a dashed line, where round ones would grow every stroke and
    /// eat the gaps. Round everywhere else, which is what makes the dots.
    public var lineCap: CGLineCap {
        self == .dashed ? .butt : .round
    }

    /// Chevron placement and size in screen points for a line of `width`, or
    /// `nil` when the pattern carries no chevrons. They stay the same size on
    /// screen at every zoom, so a caller drawing into map space divides by the
    /// zoom scale.
    public func chevronMetrics(forWidth width: Double) -> RouteChevronMetrics? {
        guard drawsChevrons else { return nil }
        let scale = self == .arrowheads ? Self.arrowheadScale : 1
        return RouteChevronMetrics(
            spacing: self == .arrowheads ? Self.arrowheadSpacing : Self.chevronSpacing,
            halfLength: max(Self.minimumChevronSize, width * Self.reachMultiplier) * scale,
            halfWidth: max(Self.minimumChevronSize, width * Self.spreadMultiplier) * scale,
            strokeWidth: max(Self.minimumChevronStroke, width * Self.strokeMultiplier) * scale
        )
    }

    // MARK: Geometry

    /// Gap between chevrons on a line, in screen points.
    private static let chevronSpacing: Double = 55
    /// Chevrons alone have to imply the path between them, so they sit closer
    /// together and are drawn larger.
    private static let arrowheadSpacing: Double = 38
    private static let arrowheadScale: Double = 1.7
    /// Chevron reach along the path, as a multiple of the line width.
    private static let reachMultiplier: Double = 1.1
    /// Chevron spread across the path, as a multiple of the line width.
    private static let spreadMultiplier: Double = 1.0
    private static let strokeMultiplier: Double = 0.55
    private static let minimumChevronSize: Double = 3
    private static let minimumChevronStroke: Double = 1.5
    private static let minimumLineWidth: Double = 1
    /// Dash and gap as multiples of the line width.
    private static let dashLengthMultiplier: Double = 3
    private static let dashGapMultiplier: Double = 2.5
    private static let dotGapMultiplier: Double = 2
    private static let minimumDashLength: Double = 6
    private static let minimumDashGap: Double = 4
    /// Not zero: a zero-length dash is not drawn at all on some paths.
    private static let dotLength: Double = 0.1
}

/// One chevron's placement and size, in screen points.
nonisolated public struct RouteChevronMetrics: Equatable, Sendable {
    /// Distance between consecutive chevrons along the path.
    public let spacing: Double
    /// Distance from a chevron's centre to its tip, along the path.
    public let halfLength: Double
    /// Distance from a chevron's centre to each tail, across the path.
    public let halfWidth: Double
    public let strokeWidth: Double

    /// How close a chevron may come to an earlier one on the same ground, the
    /// same heading or the reverse of it, before ``RouteChevronField`` drops it
    /// as a retrace.
    ///
    /// Under the spacing, so that a path which merely *bends* keeps its
    /// chevrons: the gap closes this far only once the path has turned about
    /// 145° inside one spacing. Over half of it, so that nothing the return leg
    /// of an out-and-back places can clear the outbound leg's.
    public var retraceClearance: Double { spacing * Self.retraceClearanceFraction }

    /// The same distance for two chevrons whose headings differ, where a route
    /// crosses itself. Both are worth drawing, so this is only the glyph's own
    /// footprint.
    public var overlapClearance: Double { halfLength + halfWidth }

    /// Headings this aligned, in either direction, run along the same ground
    /// rather than crossing it. cos 60°.
    public static let collinearAlignment: Double = 0.5

    private static let retraceClearanceFraction: Double = 0.75

    public init(spacing: Double, halfLength: Double, halfWidth: Double, strokeWidth: Double) {
        self.spacing = spacing
        self.halfLength = halfLength
        self.halfWidth = halfWidth
        self.strokeWidth = strokeWidth
    }
}

/// The grey a chevron is drawn in when it rides a line: near-white on a dark
/// route, near-black on a light one. Shared by the map renderer and the
/// picker's swatches.
nonisolated public enum RouteChevronShade {
    /// Kept opaque so a chevron reads even on a translucent route.
    public static let alpha: Double = 0.95

    public static func luminance(red: Double, green: Double, blue: Double) -> Double {
        redWeight * red + greenWeight * green + blueWeight * blue
    }

    /// Grey level, 0…1, for a line of this luminance.
    public static func gray(forLuminance luminance: Double) -> Double {
        luminance > darkThreshold ? darkShade : lightShade
    }

    private static let redWeight: Double = 0.299
    private static let greenWeight: Double = 0.587
    private static let blueWeight: Double = 0.114
    private static let darkThreshold: Double = 0.6
    private static let darkShade: Double = 0.15
    private static let lightShade: Double = 1.0
}
