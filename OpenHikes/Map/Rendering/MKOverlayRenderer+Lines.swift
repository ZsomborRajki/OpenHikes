//
//  MKOverlayRenderer+Lines.swift
//  OpenHikes
//
//  What the renderers that draw a line, and copies of it, all need.
//

import MapKit
import OpenHikesData

nonisolated extension MKOverlayRenderer {
    /// How far a line's stroke reaches past its bounding rectangle, in map
    /// points: the whole width of the line, with its outline when it is
    /// `outlined`. More than the half that is needed, because a reach that
    /// comes out short cuts the line off at a tile's edge.
    func strokeReach(lineWidth: CGFloat, zoomScale: MKZoomScale, outlined: Bool = true) -> Double {
        let width = Double(lineWidth)
        return (outlined ? width + RouteBorder.width(forLineWidth: width) * 2 : width)
            * Double(contentScaleFactor / zoomScale)
    }

    /// The part of `bounds`, grown by `reach`, that lies in `mapRect`, in the
    /// renderer's own points, or `nil` where there is none.
    func layerRect(over bounds: MKMapRect, reach: Double, in mapRect: MKMapRect) -> CGRect? {
        let covered = bounds.insetBy(dx: -reach, dy: -reach).intersection(mapRect)
        return covered.isNull || covered.isEmpty ? nil : rect(for: covered)
    }

    /// Runs `draw` with the context moved from this overlay's corner to
    /// `polyline`'s, which is where a renderer of `polyline` measures from.
    func drawInPlace(of polyline: MKPolyline, context: CGContext, _ draw: () -> Void) {
        let origin = overlay.boundingMapRect.origin
        let own = polyline.boundingMapRect.origin
        context.saveGState()
        context.translateBy(x: own.x - origin.x, y: own.y - origin.y)
        draw()
        context.restoreGState()
    }
}

nonisolated extension MKPolyline {
    /// The line's points, copied out.
    var mapPoints: [MKMapPoint] {
        Array(UnsafeBufferPointer(start: points(), count: pointCount))
    }
}
