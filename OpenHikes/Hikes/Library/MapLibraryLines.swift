//
//  MapLibraryLines.swift
//  OpenHikes
//
//  Draws the lines ``LibraryLines`` reads, in one overlay
//  (`LibraryLinesRenderer.swift`), and answers a tap on one.
//
//  **The order within the level** is the ground, the shared hikes' faded lines,
//  these, the open preview's line, then the selected route and everything over
//  it. These go over the shared ones, and are a little stronger, because a hike
//  in the library is the hiker's own. The preview's goes over these because it
//  is what the hiker is looking at, and a faded line laid over it would fade it
//  too.
//
//  **Two things are left out.** The selected hike, whose faded copy would show
//  through a dashed or translucent route. And everything while a trail is being
//  drawn, as the shared hikes are: the maker's map is the trail being drawn.
//
//  **No taps while a recording is under way.** The live line cannot be tapped
//  and is drawn over these. A hiker on a trail they have walked before has its
//  copy right under it, so a thumb on their own track would open that hike and
//  take them off the recording.
//

import Algorithms
import MapKit
import OpenHikesShared
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One hike's line, and the polylines MapKit draws and a tap is measured
/// against.
struct LibraryLineDrawing {
    let line: LibraryLine
    let rendered: LibraryLinesRenderer.Line

    init(line: LibraryLine) {
        self.line = line
        let polylines = line.runs.map { MKPolyline(coordinates: $0, count: $0.count) }
        // Opaque, as the hike's row tile is: the layer the lines are drawn in
        // fades them, and a hike's own alpha belongs to its selected line.
        let tint = (Color(hex: line.tintHex) ?? RouteStyle.defaultTint).opaque
        #if os(macOS)
        let color = NSColor(tint).cgColor
        #else
        let color = UIColor(tint).cgColor
        #endif
        rendered = LibraryLinesRenderer.Line(
            polylines: polylines,
            boundingMapRect: polylines.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) },
            color: color
        )
    }
}

/// What the map has drawn of the library.
struct LibraryLinesMapState {
    weak var library: LibraryLines?
    /// Asked whether a recording is under way, which takes the lines' taps
    /// away.
    weak var recording: RecordingEntry?
    /// Newest first.
    var drawings: [LibraryLineDrawing] = []
    var overlay: LibraryLinesOverlay?
    weak var renderer: LibraryLinesRenderer?
}

extension MapView.Coordinator {
    /// A little stronger than a shared hike's (``communityRouteAlpha``).
    static let libraryLineAlpha: CGFloat = 0.6
    /// A shared hike's width.
    static let libraryLineWidth: CGFloat = 3.5

    /// Applies the library's lines imperatively and observes them again, so a
    /// line landing redraws MapKit and no SwiftUI view.
    func observeLibraryLines(_ library: LibraryLines, recording: RecordingEntry, on mapView: MKMapView) {
        libraryMap.library = library
        libraryMap.recording = recording
        trackLibraryLines(library, on: mapView)
    }

    private func trackLibraryLines(_ library: LibraryLines, on mapView: MKMapView) {
        applyLibraryLines(on: mapView)
        reobserving(self, mapView, library) {
            _ = library.lines
        } onChange: { coordinator, map, model in
            coordinator.trackLibraryLines(model, on: map)
        }
    }

    /// Brings the drawn lines up to the library. The guard keeps a republish of
    /// the same lines from redrawing the map, and a line that did not change
    /// keeps its polylines, so the renderer keeps its strokes.
    func applyLibraryLines(on mapView: MKMapView) {
        let shown = isDrawingTrail ? [] : (libraryMap.library?.lines ?? []).filter { $0.hikeID != routeID }
        guard shown != libraryMap.drawings.map(\.line) else { return }
        let kept = libraryMap.drawings.keyed(by: \.line.hikeID)
        libraryMap.drawings = shown.map { line in
            if let drawing = kept[line.hikeID], drawing.line == line { return drawing }
            return LibraryLineDrawing(line: line)
        }
        guard !shown.isEmpty else {
            if let overlay = libraryMap.overlay {
                mapView.removeOverlay(overlay)
                libraryMap.overlay = nil
                libraryMap.renderer = nil
            }
            return
        }
        // Oldest first, so the newest is drawn on top.
        libraryMap.renderer?.setLines(libraryMap.drawings.reversed().map(\.rendered))
        guard libraryMap.overlay == nil else { return }
        let overlay = LibraryLinesOverlay()
        libraryMap.overlay = overlay
        insertLibraryOverlay(overlay, on: mapView)
    }

    /// Puts the library's overlay in its place in the file header's order. The
    /// place is computed as it goes on, because the shared lines and the
    /// preview's can arrive before it or after.
    private func insertLibraryOverlay(_ overlay: LibraryLinesOverlay, on mapView: MKMapView) {
        let drawn = mapView.overlays(in: .aboveLabels)
        let below: (any MKOverlay)? = communityRoutes.last { !$0.line.isPreviewed }?.polyline ?? groundOverlay
        let floor = below
            .flatMap { below in drawn.firstIndex { $0 === below } }
            .map { $0 + 1 } ?? 0
        mapView.insertOverlay(overlay, at: floor, level: .aboveLabels)
    }

    func libraryLinesRenderer(for overlay: LibraryLinesOverlay, on mapView: MKMapView) -> LibraryLinesRenderer {
        let renderer = LibraryLinesRenderer(
            overlay: overlay,
            layerAlpha: Self.libraryLineAlpha,
            lineWidth: Self.libraryLineWidth,
            // Kept following the map by `MapCoordinator+LineOutlines.swift`.
            borderColor: Self.mapBorderColor(on: mapView)
        )
        renderer.setLines(libraryMap.drawings.reversed().map(\.rendered))
        libraryMap.renderer = renderer
        return renderer
    }
}

// MARK: - Tapping one

#if canImport(UIKit)
extension MapView.Coordinator {
    /// The hike whose line a tap at `point` landed on, if any: the nearest, and
    /// nothing while a recording is under way. ``routeTapTarget(at:in:)`` owns
    /// the order lines are asked in. Each run is a line of its own, so the gap
    /// a pause leaves opens nothing.
    func libraryHikeID(forTapAt point: CGPoint, in mapView: MKMapView) -> UUID? {
        guard !libraryMap.drawings.isEmpty, libraryMap.recording?.isRecording != true else { return nil }
        let runs = libraryMap.drawings.flatMap { drawing in
            drawing.rendered.polylines.map { (hikeID: drawing.line.hikeID, polyline: $0) }
        }
        return nearestLine(to: point, among: runs.map(\.polyline), in: mapView).map { runs[$0].hikeID }
    }
}
#endif
