//
//  DirectionalPolylineRenderer+Shades.swift
//  OpenHikes
//
//  A route colored by steepness can have hundreds of stretches. Prepare
//  each one's strokes and the blend into it when a tile needs them,
//  and share them across the other tiles and zoom levels.
//

import MapKit
import OpenHikesData
import os
import UIKit

nonisolated extension DirectionalPolylineRenderer {
    struct ShadeLine {
        let shade: Shade
        let bounds: MKMapRect
        let chevronColor: CGColor
        private let blocks: [RouteLineBlock]
        private let built = OSAllocatedUnfairLock<ShadeStrokes?>(uncheckedState: nil)

        init(_ shade: Shade, hasMarks: Bool, chevronColor: CGColor) {
            self.shade = shade
            bounds = shade.polyline.boundingMapRect
            self.chevronColor = chevronColor
            blocks = hasMarks ? RouteLineBlock.blocks(in: shade.polyline) : []
        }

        func strokes(after previous: Self?, style: ShadeStyle, blendFloor: Double) -> ShadeStrokes {
            built.withLockUnchecked { prepared in
                var strokes = prepared ?? ShadeStrokes(shade, style: style)
                if !strokes.checkedBlend, let previous {
                    // A fade lies entirely inside the two stretches. If even
                    // they are too short, keep it for a closer zoom.
                    let extent = bounds.union(previous.bounds).size
                    if max(extent.width, extent.height) > blendFloor {
                        strokes.blend = RouteShadeBlend.piece(from: previous.shade, to: shade)
                        strokes.checkedBlend = true
                    }
                }
                prepared = strokes
                return strokes
            }
        }

        func carries(_ point: MKMapPoint, within tolerance: Double) -> Bool {
            guard bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return false }
            let squared = tolerance * tolerance
            let center = CGPoint(x: point.x, y: point.y)
            let points = shade.polyline.points()
            for block in blocks where block.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) {
                for leg in block.legs {
                    let a = points[leg], b = points[leg + 1]
                    let segment = PlaneSegment(start: CGPoint(x: a.x, y: a.y), end: CGPoint(x: b.x, y: b.y))
                    if segment.squaredDistance(to: center) <= squared { return true }
                }
            }
            return false
        }
    }

    /// All strokes in a draw share the same style, even if the user
    /// changes the outline while a tile is being painted.
    struct ShadeStyle {
        let cap: CGLineCap
        let width: Double
        let scale: CGFloat
        let border: CGColor?
        let dashes: [Double]
        // swiftlint:disable:next legacy_objc_type
        let scaledDashes: [NSNumber]
        let clearWidth: CGFloat

        init(pattern: RouteLinePattern, width: Double, scale: CGFloat, border: CGColor?) {
            cap = pattern.lineCap
            self.width = width
            self.scale = scale
            self.border = border
            dashes = pattern.dashLengths(forWidth: width)
            // swiftlint:disable:next legacy_objc_type
            scaledDashes = dashes.map { NSNumber(value: $0 * scale) }
            let outline = (border?.alpha ?? 0) > 0 ? RouteBorder.width(forLineWidth: width) : 0
            let extra = dashes.isEmpty ? 0 : DirectionalPolylineRenderer.holeOverreach
            clearWidth = CGFloat(width + outline * 2) * scale + extra
        }
    }

    struct ShadeStrokes {
        let polyline: MKPolyline
        let bounds: MKMapRect
        let clear: MKPolylineRenderer
        let border: MKPolylineRenderer?
        let fill: MKPolylineRenderer
        var blend: RouteShadeBlend.Piece?
        var checkedBlend = false

        init(_ shade: Shade, style: ShadeStyle) {
            polyline = shade.polyline
            bounds = shade.polyline.boundingMapRect
            clear = MKPolylineRenderer(polyline: shade.polyline)
            clear.lineWidth = style.clearWidth
            clear.lineJoin = .round
            clear.lineCap = .butt
            clear.strokeColor = .black

            fill = MKPolylineRenderer(polyline: shade.polyline)
            fill.lineWidth = CGFloat(style.width) * style.scale
            fill.lineJoin = .round
            fill.lineCap = style.cap
            fill.lineDashPattern = style.scaledDashes.isEmpty ? nil : style.scaledDashes
            fill.strokeColor = UIColor(cgColor: shade.color)

            if let color = style.border, color.alpha > 0 {
                border = RouteBorderLine.make(
                    for: shade.polyline,
                    lineWidth: style.width,
                    dashes: style.dashes,
                    cap: style.cap,
                    color: color,
                    scale: style.scale
                )
            } else {
                border = nil
            }
        }
    }
}
