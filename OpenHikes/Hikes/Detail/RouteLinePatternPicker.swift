//
//  RouteLinePatternPicker.swift
//  OpenHikes
//
//  Picks a hike's ``RouteLinePattern`` from swatches that draw the line as the
//  map will, in the route's own colour.
//
//  A view of its own: a colour drag writes the hike continuously, and repaints
//  five small swatches rather than the screen around them.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

struct RouteLinePatternPicker: View {
    let hike: Hike
    /// Whether the map the line is on is drawn dark.
    let onDarkMap: Bool

    private static let tileCornerRadius: CGFloat = 10
    /// Under the 6pt gap between swatches, so the five stay distinct targets
    /// and their glass still blends where they meet.
    private static let glassSpacing: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The caption names the chosen style: two of the five swatches
            // differ only in how long the strokes are, and a pale tint leaves
            // its own selection border unreadable.
            HStack {
                Label("Line style", systemImage: "scribble.variable")
                Spacer()
                Text(hike.routeLinePattern.title)
                    .foregroundStyle(.secondary)
            }
            .font(.caption.weight(.medium))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Line style")
            .accessibilityValue(hike.routeLinePattern.title)
            // Static text, or the merged node has no trait and the audit
            // measures its hit region: a `.caption` line, at 14.9 pt, fails.
            // Growing the row would give a tap target to something nobody
            // taps.
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("route-pattern-caption")
            GlassStack(spacing: Self.glassSpacing) {
                HStack(spacing: 6) {
                    ForEach(RouteLinePattern.displayOrder) { pattern in
                        swatchButton(for: pattern)
                    }
                }
            }
        }
        // Felt as well, because the line it changes is on a map behind this
        // sheet.
        .sensoryFeedback(
            HapticMoment.choiceChanged.feedback,
            trigger: hike.routeLinePattern
        )
    }

    private func swatchButton(for pattern: RouteLinePattern) -> some View {
        let swatchHeight: CGFloat = 26
        let isSelected = hike.routeLinePattern == pattern
        return Button {
            hike.routeLinePattern = pattern
        } label: {
            RouteLinePatternSwatch(
                pattern: pattern,
                tint: hike.tintOpaque,
                border: hike.routeBorder(onDarkMap: onDarkMap)
            )
            .frame(height: swatchHeight)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .routeSwatchGround(onDarkMap: onDarkMap, cornerRadius: Self.tileCornerRadius)
            // Above `.glassSurface` in the modifier order, which draws the
            // border as content. The other way round it is a stroke over a
            // `glassEffect`, and the `GlassEffectContainer`'s render pass
            // thins it to the hairline every unselected swatch carries.
            .overlay {
                RoundedRectangle(cornerRadius: Self.tileCornerRadius)
                    .strokeBorder(
                        isSelected ? hike.tintOpaque : .clear,
                        lineWidth: 2
                    )
            }
            // The same glass under every swatch. Tinting the selected one
            // fills it with the colour its line is drawn in, and hides the
            // pattern.
            .glassSurface(
                .regular.interactive(),
                in: .rect(cornerRadius: Self.tileCornerRadius)
            )
        }
        .buttonStyle(.plain)
        // On the leaf: a container's identifier is pushed down onto every
        // swatch.
        .accessibilityIdentifier("route-pattern-\(pattern.rawValue)")
        .accessibilityLabel(pattern.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// A short run of route drawn as ``RouteLinePattern`` tells the map to draw
/// it, in the same ``RouteBorder``. Only the chevrons' spacing differs,
/// because a swatch is too short for the map's.
struct RouteLinePatternSwatch: View {
    let pattern: RouteLinePattern
    let tint: Color
    /// Clear draws no border, as on the map.
    var border: Color = .clear
    /// Fixed: the swatch is about 26 pt tall, so a 12 pt route would fill it,
    /// and reading the hike's width would repaint every swatch on each step of
    /// a width drag.
    var lineWidth: Double = 4

    /// Chevrons across the swatch, evenly spaced with a half-gap at each end.
    private static let chevronCount = 3

    var body: some View {
        Canvas { context, size in
            draw(in: context, size: size)
        }
        .accessibilityHidden(true)
    }

    private func draw(in context: GraphicsContext, size: CGSize) {
        let midY = size.height / 2
        var line = Path()
        line.move(to: CGPoint(x: 0, y: midY))
        line.addLine(to: CGPoint(x: size.width, y: midY))
        let lineStyle = StrokeStyle(
            lineWidth: lineWidth,
            lineCap: pattern.lineCap,
            dash: pattern.dashLengths(forWidth: lineWidth).map { CGFloat($0) }
        )
        let metrics = pattern.chevronMetrics(forWidth: lineWidth)
        let chevrons = metrics.map { chevronPath(for: $0, width: size.width, midY: midY) }
        let borderWidth = RouteBorder.width(forLineWidth: lineWidth)

        // Underneath everything, as on the map: the line and the chevrons
        // again, wider, with the line cleared back out.
        if pattern.drawsLine {
            let dashes = RouteBorder.dashes(
                outlining: pattern.dashLengths(forWidth: lineWidth),
                cap: pattern.lineCap,
                borderWidth: borderWidth
            )
            context.stroke(
                line,
                with: .color(border),
                style: StrokeStyle(
                    lineWidth: lineWidth + borderWidth * 2,
                    lineCap: pattern.lineCap,
                    lineJoin: .round,
                    dash: dashes.lengths.map { CGFloat($0) },
                    dashPhase: dashes.phase
                )
            )
            var knockout = context
            knockout.blendMode = .clear
            knockout.stroke(line, with: .color(.black), style: lineStyle)
        }
        if let metrics, let chevrons {
            context.stroke(
                chevrons,
                with: .color(border),
                style: Self.chevronStyle(width: metrics.strokeWidth + borderWidth * 2)
            )
        }

        if pattern.drawsLine {
            context.stroke(line, with: .color(tint), style: lineStyle)
        }
        if let metrics, let chevrons {
            context.stroke(chevrons, with: .color(chevronColor), style: Self.chevronStyle(width: metrics.strokeWidth))
        }
    }

    private static func chevronStyle(width: Double) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }

    private func chevronPath(for metrics: RouteChevronMetrics, width: Double, midY: Double) -> Path {
        let step = width / Double(Self.chevronCount)
        var chevrons = Path()
        for index in 0..<Self.chevronCount {
            let x = step * (Double(index) + 0.5)
            chevrons.move(to: CGPoint(x: x - metrics.halfLength, y: midY - metrics.halfWidth))
            chevrons.addLine(to: CGPoint(x: x + metrics.halfLength, y: midY))
            chevrons.addLine(to: CGPoint(x: x - metrics.halfLength, y: midY + metrics.halfWidth))
        }
        return chevrons
    }

    private var chevronColor: Color {
        guard !pattern.chevronsUseRouteTint else { return tint }
        return Color(white: RouteChevronShade.gray(forLuminance: tint.luminance))
            .opacity(RouteChevronShade.alpha)
    }
}

extension View {
    /// Stands a swatch on the ground the map draws its line over: the
    /// OpenHikes map's land, light or dark, which is near enough to any other
    /// map's.
    ///
    /// The border stands off the *map*, and the sheet follows the phone, so on
    /// plain glass a white line in a white border came to 1.2:1.
    func routeSwatchGround(onDarkMap isDark: Bool, cornerRadius: CGFloat) -> some View {
        let palette = isDark ? VectorTilePalette.dark : .carto
        return background(Color(cgColor: palette.color(VectorTileStyle.land, as: .fill)))
            .clipShape(.rect(cornerRadius: cornerRadius))
    }
}
