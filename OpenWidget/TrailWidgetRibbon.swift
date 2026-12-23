//
//  TrailWidgetRibbon.swift
//  OpenWidget
//
//  The Trail widget's elevation ribbon: the shape of the route's climb as a
//  low silhouette along the bottom edge, where the progress hairline was.
//
//  **It is the progress bar, with the trail's shape.** With nobody on the
//  trail it is the whole climb in one shade, which a placed widget shows most
//  of the time, and is what makes one trail's widget look unlike another's.
//  With a hiker on it, the ground behind them is filled in the trail's color
//  and they stand on the line as a dot, so one glance says how far along they
//  are and what is still to climb.
//
//  **Position, not coverage.** The hairline drew how much of the trail was
//  hiked. A silhouette is a picture of the ground, and filling its first
//  third for a hiker who walked its last third would shade ground they never
//  stood on. So the fill is the ground behind the hiker, by where they are
//  and which way they are going (`TrailWayBehind`), which is also what the
//  map above it draws at the line's full width. The percentage hiked is
//  still what VoiceOver hears, and what the Trail Stats widget's bar draws.
//
//  **It stands on the widget's bottom edge, and runs out to its sides.** A
//  rendered map leaves room under its trail, and none to spare: a ribbon
//  inside the widget's margins stood in the trail's lowest stretch on every
//  trail that fills the widget's height, which in a medium widget is nearly
//  all of them. So it is drawn with the map, in the widget's background,
//  which is the one layer that reaches the edge: the content above it is
//  held in by the system's margins as well as the widget's own padding. The
//  route itself still runs between those, under the ends of the words above
//  it, and the ground carries on level from its two ends to the widget's
//  sides.
//
//  **It is as tall as the line above it lets it be.** The room under a
//  trail is the trail's (`TrailLineRoom`): a line that fills the map's
//  height comes down to within a few points of the ribbon, and its end mark
//  further. Where the ribbon's own outline would reach what is drawn there,
//  the ribbon is drawn lower (`height(under:within:width:)`).
//
//  A route with no heights has no ribbon, and keeps the hairline.
//

import OpenHikesShared
import SwiftUI

/// Where a profile's heights are drawn in a chart of a given size. Shared by
/// the ribbon and the Trail Stats widget's profile, which differ only in the
/// room each leaves above the highest point and under the lowest.
nonisolated struct TrailProfileFrame {
    /// Room above the highest point, for the hiker's mark.
    let topInset: Double
    /// The least fill under the lowest point, so it is not a bare edge.
    let floorInset: Double

    /// Where `fraction` of the way along the route is drawn.
    func point(at fraction: Double, of profile: TrailStatsProfile, in size: CGSize) -> CGPoint {
        let rise = max(0, size.height - topInset - floorInset)
        return CGPoint(
            x: fraction.clamped(to: 0...1) * size.width,
            y: topInset + (1 - profile.level(at: fraction)) * rise
        )
    }

    /// Where the heights of one walked piece are drawn, in order.
    func points(of run: Range<Int>, of profile: TrailStatsProfile, in size: CGSize) -> [CGPoint] {
        let last = max(1, profile.levels.count - 1)
        return run.map { point(at: Double($0) / Double(last), of: profile, in: size) }
    }
}

/// The line along the top of one walked piece of a profile, to be stroked
/// with a round cap, and the ground under it.
nonisolated struct TrailProfileOutline {
    private(set) var line = Path()
    private(set) var ground: Path

    /// - Parameter floor: where the ground ends, down from the chart's top.
    init?(through points: [CGPoint], floor: Double) {
        guard let first = points.first, let last = points.last else { return nil }
        line.addLines(points)
        ground = line
        ground.addLine(to: CGPoint(x: last.x, y: floor))
        ground.addLine(to: CGPoint(x: first.x, y: floor))
        ground.closeSubpath()
        // A piece too short for a second height is still drawn: the round
        // cap makes a dot of its one point.
        if points.count == 1 { line.addLine(to: first) }
    }
}

struct TrailWidgetRibbon: View {
    let profile: TrailStatsProfile
    /// Where the hiker is and which side of them is behind, or `nil` with
    /// nobody on the trail.
    let wayBehind: TrailWayBehind?
    let tint: Color
    /// Over a rendered map, where the ribbon is drawn light to stand on the
    /// scrim. Otherwise it takes the label colors of the plain fill.
    let onMap: Bool
    /// How far in from the ribbon's two sides the route starts and ends:
    /// where the widget's content does, when the ribbon runs to its edges.
    let sideInset: Double

    enum Metrics {
        static let frame = TrailProfileFrame(topInset: 4, floorInset: 3)
        /// The least there is between the ribbon's outline and what is
        /// drawn on the line above it.
        static let clearance: Double = 1.5
        /// How wide a stretch of the outline is held, at its highest,
        /// under the least room over it.
        static let step: Double = 2
        static let edgeWidth: Double = 1.25
        static let markDiameter: Double = 5
        static let markRingDiameter: Double = 8
        static let mapFillOpacity: Double = 0.3
        static let mapEdgeOpacity: Double = 0.9
        static let plainFillOpacity: Double = 0.22
        static let plainEdgeOpacity: Double = 0.55
        static let behindFillOpacity: Double = 0.92
    }

    /// The shades of one part of the ribbon: the ground under the line, and
    /// the line.
    private struct Shades {
        let fill: GraphicsContext.Shading
        let edge: GraphicsContext.Shading
    }

    /// The whole ribbon with nobody on the trail, and the way ahead with
    /// somebody on it.
    private var plain: Shades {
        onMap
            ? Shades(
                fill: .color(.white.opacity(Metrics.mapFillOpacity)),
                edge: .color(.white.opacity(Metrics.mapEdgeOpacity))
            )
            : Shades(
                fill: .color(.secondary.opacity(Metrics.plainFillOpacity)),
                edge: .color(.secondary.opacity(Metrics.plainEdgeOpacity))
            )
    }

    /// The ground behind the hiker.
    private var walked: Shades {
        Shades(
            fill: .color(tint.opacity(Metrics.behindFillOpacity)),
            edge: onMap ? .color(.white) : .color(tint)
        )
    }

    var body: some View {
        Canvas { context, size in
            Self.draw(profile, shades: plain, in: size, sideInset: sideInset, context: &context)
            guard let wayBehind else { return }
            var behind = context
            behind.clip(to: Path(Self.rect(behind: wayBehind, in: size, sideInset: sideInset)))
            Self.draw(profile, shades: walked, in: size, sideInset: sideInset, context: &behind)
            Self.drawMark(
                at: Self.mark(of: wayBehind, on: profile, in: size, sideInset: sideInset),
                tint: tint,
                in: &context
            )
        }
        .accessibilityHidden(true)
    }

    /// How tall the ribbon stands, `width` wide, under a line that leaves
    /// `room` under it: as tall as `heights` allows where its outline, and
    /// the hiker's mark on it, stay clear of everything drawn on the line.
    ///
    /// The outline's height is the ground's level times the ribbon's rise,
    /// so each place along it says how much rise the room over it allows,
    /// and the ribbon takes the least of them. Low ground says nothing: it
    /// is drawn at the ribbon's floor however tall the ribbon is. That is
    /// what keeps a trail whose lowest point is its start, with its mark,
    /// from flattening the ribbon of the climb that begins there.
    ///
    /// - Parameter room: `nil` with no map under the line, which is then
    ///   fitted clear of the widget's foot.
    func height(under room: TrailLineRoom?, within heights: ClosedRange<Double>, width: Double) -> Double {
        guard let room, width > 0 else { return heights.upperBound }
        let frame = Metrics.frame
        var tallest = heights.upperBound

        func keep(level: Double, reach: Double, clearOf span: ClosedRange<Double>) {
            guard level > 0 else { return }
            let rise = room.least(over: span) - Metrics.clearance - frame.floorInset - reach
            tallest = min(tallest, frame.topInset + frame.floorInset + rise / level)
        }

        // The route runs between the ribbon's two sides, and the ground
        // carries on level from its ends.
        let routeWidth = max(0, width - sideInset * 2)
        func highest(from: Double, upTo: Double) -> Double {
            guard routeWidth > 0 else { return profile.highestLevel(over: 0...1) }
            return profile.highestLevel(over: ((from - sideInset) / routeWidth)...((upTo - sideInset) / routeWidth))
        }
        var from = 0.0
        while from < width {
            let upTo = min(width, from + Metrics.step)
            keep(level: highest(from: from, upTo: upTo), reach: Metrics.edgeWidth / 2, clearOf: from...upTo)
            from = upTo
        }
        if let wayBehind {
            let reach = Metrics.markRingDiameter / 2
            let mark = Self.mark(
                of: wayBehind,
                on: profile,
                in: CGSize(width: width, height: heights.upperBound),
                sideInset: sideInset
            )
            let ground = profile.level(at: wayBehind.position)
            keep(level: ground, reach: reach, clearOf: (mark.x - reach)...(mark.x + reach))
        }
        return max(heights.lowerBound, tallest)
    }

    /// The room the route itself is drawn in: the ribbon less its two sides.
    private static func route(in size: CGSize, sideInset: Double) -> CGSize {
        CGSize(width: max(0, size.width - sideInset * 2), height: size.height)
    }

    /// The part of a ribbon of `size` that is behind the hiker.
    ///
    /// The level ground past either end of the route goes with that end: it
    /// is behind a hiker who has left the end behind, and with nothing
    /// behind them nothing is.
    static func rect(behind way: TrailWayBehind, in size: CGSize, sideInset: Double) -> CGRect {
        let fractions = way.fractions
        guard fractions.lowerBound < fractions.upperBound else { return .zero }
        let width = route(in: size, sideInset: sideInset).width
        let from = fractions.lowerBound <= 0 ? 0 : sideInset + fractions.lowerBound * width
        let upTo = fractions.upperBound >= 1 ? size.width : sideInset + fractions.upperBound * width
        return CGRect(x: from, y: 0, width: upTo - from, height: size.height)
    }

    /// Where the hiker's dot stands: on the line, and held inside the
    /// ribbon at either end of it, where half of it would be cut off.
    static func mark(
        of way: TrailWayBehind,
        on profile: TrailStatsProfile,
        in size: CGSize,
        sideInset: Double
    ) -> CGPoint {
        let point = Metrics.frame.point(at: way.position, of: profile, in: route(in: size, sideInset: sideInset))
        let reach = Metrics.markRingDiameter / 2
        guard size.width > Metrics.markRingDiameter else { return CGPoint(x: point.x + sideInset, y: point.y) }
        return CGPoint(x: (point.x + sideInset).clamped(to: reach...(size.width - reach)), y: point.y)
    }

    /// Each walked piece of the route as ground with a line along its top.
    /// A lift or a drive between two of them is a gap, as on the Trail Stats
    /// widget's profile: the route counts no climb there.
    private static func draw(
        _ profile: TrailStatsProfile,
        shades: Shades,
        in size: CGSize,
        sideInset: Double,
        context: inout GraphicsContext
    ) {
        let room = route(in: size, sideInset: sideInset)
        for run in profile.runs {
            var points = Metrics.frame.points(of: run, of: profile, in: room)
                .map { CGPoint(x: $0.x + sideInset, y: $0.y) }
            // Level from the route's two ends out to the ribbon's sides.
            if run.lowerBound == 0, let start = points.first {
                points.insert(CGPoint(x: 0, y: start.y), at: 0)
            }
            if run.upperBound == profile.levels.count, let end = points.last {
                points.append(CGPoint(x: size.width, y: end.y))
            }
            guard let outline = TrailProfileOutline(through: points, floor: size.height) else { continue }
            context.fill(outline.ground, with: shades.fill)
            context.stroke(
                outline.line,
                with: shades.edge,
                style: StrokeStyle(lineWidth: Metrics.edgeWidth, lineCap: .round, lineJoin: .round)
            )
        }
    }

    /// The hiker, as the map above draws them: the trail's color on white.
    private static func drawMark(at point: CGPoint, tint: Color, in context: inout GraphicsContext) {
        func disc(_ diameter: Double) -> Path {
            Path(ellipseIn: CGRect(
                x: point.x - diameter / 2,
                y: point.y - diameter / 2,
                width: diameter,
                height: diameter
            ))
        }
        context.fill(disc(Metrics.markRingDiameter), with: .color(.white))
        context.fill(disc(Metrics.markDiameter), with: .color(tint))
    }
}
