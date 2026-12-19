//
//  MapTrailDraftTracing.swift
//  OpenHikes
//
//  Drawing the route on the map with a finger: the button that turns it on,
//  the stroke under the finger, and the line it leaves while its route is
//  being worked out.
//
//  ## The button
//
//  On the map's leading edge, in the slot above the credit line: where the
//  record button stands on the main screen, by the owner's decision. The
//  maker's screen is a pushed one, so neither pill that takes that slot is
//  up while this is (`MapTrailDraftControls.swift`), and the junction
//  warnings button, which a walk under way offers on every screen, stands on
//  it. A toggle, shown as that one shows its state: the glyph in the label
//  colour while off and in the accent while on, and `.selected` for
//  VoiceOver. What a tap does is ``TrailDraftTracing``'s, the paywall
//  included.
//
//  ## One finger draws, two move the map
//
//  A map has one meaning for a finger dragged across it, and it is *pan*.
//  While drawing is on, that finger draws instead. Nothing of MapKit's is
//  switched off for it: the stroke's recognizer asks that every recognizer
//  of the map's own wait until it has failed
//  (`gestureRecognizer(_:shouldBeRequiredToFailBy:)`), so one finger that
//  moves is a stroke and never also a pan, or the zoom a double tap and a
//  drag would be. And it fails the moment a second finger is down
//  (``TrailStrokeRecognizer``), which leaves two fingers to MapKit as they
//  always were: they move the map, pinch it and turn it. A line longer than
//  the screen is drawn a stretch at a time, and the map has to move between
//  the stretches without leaving the mode.
//
//  An earlier draft took the map's scrolling and tilt away while drawing was
//  on and moved the map itself under two fingers. That was a second pan to
//  keep in step with MapKit's pinch, and a setting of the map's to hand back
//  on every way out of the mode.
//
//  **A second finger that lands on a stroke already begun ends it, and
//  draws nothing.** The maker has no undo, so a pinch whose first finger
//  moved before its second came down must not leave a route behind.
//
//  A tap and a press keep their meanings, and so does the press that moves a
//  stop: a finger that rests on a pin takes hold of it, and one that moves
//  at once draws from it (`MapTrailDraftDrag.swift`). Neither press begins
//  under a stroke, and no stroke begins under a press.
//
//  ## The stroke is drawn on the screen, and the line it leaves on the map
//
//  Under the finger the stroke is a layer over the map, in the screen's own
//  points: it is drawn at the display's rate, and an overlay replaced at
//  that rate would be a renderer made per frame. The moment the finger lifts
//  the stroke is on the map instead, as an overlay in the short dash of a
//  leg still being routed, where it stays through a pan until its route
//  lands (``TrailDraftTracing/pending``).
//
//  ## How far a finger reaches
//
//  The stroke is handed over with what ``traceReachPoints`` comes to on the
//  ground where it was drawn, which is the one thing about the screen the
//  matcher needs — see `TrailStroke.swift`.
//

import MapKit
import OpenHikesData
import OpenHikesShared
import SwiftUI
#if canImport(UIKit)
// The whole of UIKit, and with it what a recognizer's subclass may set: its
// own state.
import UIKit.UIGestureRecognizerSubclass
#endif

#if os(iOS)
/// What the coordinator keeps of drawing with a finger.
struct TrailTraceMapParts {
    weak var glass: UIView?
    weak var button: UIButton?
    weak var canvas: TrailStrokeCanvas?
    var clearance: CreditLineClearance?
    var isObserving = false
    /// The opacity the sheet's position alone calls for, as the camera
    /// pill's ``MapView/Coordinator/photoControlsSheetAlpha`` is.
    var sheetAlpha: CGFloat = 1
    var drawRecognizer: TrailStrokeRecognizer?
    /// The stroke under the finger, in the map view's points.
    var points: [CGPoint] = []
    /// The strokes drawn dashed, and what each was drawn from.
    var pending: [TrailStroke] = []
    var pendingLines: [MKPolyline] = []
}

/// The stroke under the finger: one path, in the screen's points, over the
/// map and under its controls. It takes no touches.
/// The finger that draws: a pan that is one finger's and nobody else's.
///
/// A pan asked for one touch at most ignores a second finger and goes on
/// following the first. This one gives up instead, before it has begun or
/// after, because a second finger means the gesture was never a stroke: see
/// the file header.
///
/// And it gives up as the finger comes down wherever no stroke may begin, a
/// control or a map that is not being drawn on, rather than when the finger
/// has moved. Every gesture of MapKit's waits for this one to fail, and
/// should wait no longer than it has to.
final class TrailStrokeRecognizer: UIPanGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if Self.fingersDown(in: event, on: view) > 1 {
            switch state {
            case .possible: state = .failed
            case .began, .changed: state = .cancelled
            default: break
            }
        } else if state == .possible, delegate?.gestureRecognizerShouldBegin?(self) == false {
            state = .failed
        }
    }

    /// How many fingers are on `view` or anything in it.
    private static func fingersDown(in event: UIEvent, on view: UIView?) -> Int {
        guard let view, let touches = event.allTouches else { return 0 }
        return touches.count { touch in
            switch touch.phase {
            case .ended, .cancelled: false
            default: touch.view?.isDescendant(of: view) == true
            }
        }
    }
}

final class TrailStrokeCanvas: UIView {
    override static var layerClass: AnyClass { CAShapeLayer.self }

    private var shape: CAShapeLayer? { layer as? CAShapeLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        shape?.fillColor = nil
        shape?.lineWidth = MapView.Coordinator.traceStrokeWidth
        shape?.lineCap = .round
        shape?.lineJoin = .round
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func draw(_ points: [CGPoint], in color: UIColor) {
        guard let first = points.first else {
            shape?.path = nil
            return
        }
        let path = UIBezierPath()
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        shape?.strokeColor = color.cgColor
        shape?.path = path.cgPath
    }
}

extension MapView.Coordinator {
    /// How far from a path a finger may draw and still mean it, on screen:
    /// a little more than the reach a tap on a line is given
    /// (``lineTapTolerancePoints``), since a finger that is moving is less
    /// sure of itself than one put down.
    static let traceReachPoints: CGFloat = 30
    static let traceStrokeWidth: CGFloat = 5
    /// How far the finger moves before the stroke takes another point.
    private static let traceStepPoints: CGFloat = 3

    // MARK: Observation

    /// Follows the maker's drawing switch and the strokes it is working on.
    /// Called from `makeMapView`, after the controls exist.
    func observeTrailDraftTracing(_ controller: TrailDraftController, on mapView: MKMapView) {
        guard !traceMap.isObserving else { return }
        traceMap.isObserving = true
        installTraceRecognizer(on: mapView)
        applyTrailDraftTracing(controller, on: mapView, animated: false)
        trackTrailDraftTracing(controller, on: mapView)
    }

    private func trackTrailDraftTracing(_ controller: TrailDraftController, on mapView: MKMapView) {
        reobserving(self, mapView, controller) {
            _ = controller.isEditing
            _ = controller.tracing.isOn
            _ = controller.tracing.pending
        } onChange: { coordinator, map, model in
            coordinator.applyTrailDraftTracing(model, on: map, animated: true)
            coordinator.trackTrailDraftTracing(model, on: map)
        }
    }

    private func applyTrailDraftTracing(_ controller: TrailDraftController, on mapView: MKMapView, animated: Bool) {
        let isOffered = controller.isEditing
        let isDrawing = isOffered && controller.tracing.isOn
        if let glass = traceMap.glass, let button = traceMap.button {
            button.configuration?.baseForegroundColor = isDrawing ? Self.accentAsset : .label
            button.accessibilityTraits = isDrawing ? [.button, .selected] : .button
            glass.fadeMapControl(
                visible: isOffered,
                restingAlpha: traceMap.sheetAlpha,
                animated: animated
            ) { [weak self] in
                self?.trailDraftController?.isEditing != true
            }
        }
        // The junction warnings button stands on this one while it is up.
        applyJunctionButtonPlacement()
        setTraceMode(isDrawing)
        applyPendingStrokes(isOffered ? controller.tracing.pending : [], on: mapView)
    }

    /// The button rides the sheet with the rest of its column.
    func applyTraceButtonAlpha(_ alpha: CGFloat) {
        traceMap.sheetAlpha = alpha
        guard let glass = traceMap.glass,
              trailDraftController?.isEditing == true,
              glass.alpha != alpha
        else { return }
        glass.alpha = alpha
    }

    // MARK: The mode

    /// Takes the map's scrolling and tilt for drawing, or hands them back —
    /// see the file header. Idempotent: what the map allowed is remembered
    /// once, when drawing takes it.
    func setTraceMode(_ isDrawing: Bool) {
        guard traceMap.drawRecognizer?.isEnabled != isDrawing else { return }
        traceMap.drawRecognizer?.isEnabled = isDrawing
        if !isDrawing { clearTraceStroke() }
    }

    private func installTraceRecognizer(on mapView: MKMapView) {
        guard traceMap.drawRecognizer == nil else { return }
        let draw = TrailStrokeRecognizer(target: self, action: #selector(handleTraceDraw(_:)))
        draw.maximumNumberOfTouches = 1
        // The delegate every recognizer on this map shares, which is where
        // each is told where it may begin and what waits for it.
        draw.delegate = self
        draw.isEnabled = false
        mapView.addGestureRecognizer(draw)
        traceMap.drawRecognizer = draw
    }

    /// Whether a finger is drawing right now, which is what keeps the press
    /// that drops a pin and the one that takes hold of a stop from answering
    /// a finger that paused half way along its line.
    var isTracingStroke: Bool { !traceMap.points.isEmpty }

    /// Whether `other` has to wait for `recognizer` to fail: every
    /// recognizer of MapKit's own, for the stroke's. This file's header has
    /// the argument. MapKit's are on the map or inside it and answer to
    /// MapKit, and this coordinator's own answer to it, which is how the two
    /// are told apart. A recognizer above the map, the system's among them,
    /// is nobody's to hold back.
    func mustWaitForTraceStroke(_ other: UIGestureRecognizer, behind recognizer: UIGestureRecognizer) -> Bool {
        guard recognizer === traceMap.drawRecognizer, other.delegate !== self,
              let mapView = recognizer.view else { return false }
        return other.view?.isDescendant(of: mapView) == true
    }

    /// Whether one of the maker's presses has taken the finger: a pin was
    /// dropped under it, or it holds a stop.
    private func isPressRecognized(on mapView: MKMapView) -> Bool {
        (mapView.gestureRecognizers ?? []).contains { recognizer in
            guard recognizer is TrailDraftPinDropRecognizer || recognizer === trailDraftDragRecognizer else {
                return false
            }
            return recognizer.state == .began || recognizer.state == .changed
        }
    }

    func mayBeginTraceStroke(at point: CGPoint, in mapView: MKMapView) -> Bool {
        guard let controller = trailDraftController, controller.isEditing, controller.tracing.isOn,
              controller.draft.drag == nil, !isPressRecognized(on: mapView) else { return false }
        var view = mapView.hitTest(point, with: nil)
        while let current = view, current !== mapView {
            if current is UIControl || current === traceMap.glass { return false }
            view = current.superview
        }
        return true
    }

    // MARK: The stroke

    @objc func handleTraceDraw(_ recognizer: TrailStrokeRecognizer) {
        guard let mapView = recognizer.view as? MKMapView else { return }
        let point = recognizer.location(in: mapView)
        switch recognizer.state {
        case .began:
            beginTraceStroke(at: point, on: mapView)
        case .changed:
            extendTraceStroke(to: point, on: mapView)
        case .ended:
            extendTraceStroke(to: point, on: mapView)
            endTraceStroke(on: mapView)
        // A finger taken away by something that is not the hiker draws
        // nothing, as it moves no stop.
        case .cancelled, .failed:
            clearTraceStroke()
        case .possible: break
        @unknown default:
            clearTraceStroke()
        }
    }

    func beginTraceStroke(at point: CGPoint, on mapView: MKMapView) {
        traceMap.points = [point]
        drawTraceStroke(on: mapView)
    }

    func extendTraceStroke(to point: CGPoint, on mapView: MKMapView) {
        guard let last = traceMap.points.last,
              hypot(point.x - last.x, point.y - last.y) >= Self.traceStepPoints else { return }
        traceMap.points.append(point)
        drawTraceStroke(on: mapView)
    }

    /// Hands the finished stroke to the maker and takes it off the screen:
    /// the maker's own dashed line is on the map in its place by the time
    /// this returns.
    func endTraceStroke(on mapView: MKMapView) {
        let points = traceMap.points
        clearTraceStroke()
        guard points.count > 1, let controller = trailDraftController else { return }
        let stroke = TrailStroke(
            points.map { mapView.convert($0, toCoordinateFrom: mapView) },
            reachMeters: Self.traceReachMeters(around: points, on: mapView)
        )
        guard stroke.isALine else { return }
        controller.trace(stroke)
        HapticMoment.targetHit.play()
    }

    func clearTraceStroke() {
        guard !traceMap.points.isEmpty else { return }
        traceMap.points = []
        traceMap.canvas?.draw([], in: .clear)
    }

    private func drawTraceStroke(on mapView: MKMapView) {
        traceMap.canvas?.draw(traceMap.points, in: Self.trailDraftTint(on: mapView))
    }

    /// What ``traceReachPoints`` is on the ground in the middle of a stroke.
    static func traceReachMeters(around points: [CGPoint], on mapView: MKMapView) -> Double {
        guard let first = points.first else { return TrailStroke.minimumReachMeters }
        let box = points.reduce(CGRect(origin: first, size: .zero)) { box, point in
            box.union(CGRect(origin: point, size: .zero))
        }
        let middle = CGPoint(x: box.midX, y: box.midY)
        let beside = CGPoint(x: middle.x + traceReachPoints, y: middle.y)
        return RouteGeometry.distanceMeters(
            from: mapView.convert(middle, toCoordinateFrom: mapView),
            to: mapView.convert(beside, toCoordinateFrom: mapView)
        )
    }

    // MARK: The lines waiting for their routes

    /// Brings the dashed lines on the map up to the strokes still waiting.
    private func applyPendingStrokes(_ wanted: [TrailStroke], on mapView: MKMapView) {
        guard wanted != traceMap.pending else { return }
        mapView.removeOverlays(traceMap.pendingLines)
        traceMap.pending = wanted
        traceMap.pendingLines = wanted.map { stroke in
            let coordinates = stroke.coordinates.map(\.clCoordinate)
            return MKPolyline(coordinates: coordinates, count: coordinates.count)
        }
        // The level the legs are drawn at, for the reason they are: the tile
        // overlay is opaque, so anything below it is buried.
        for line in traceMap.pendingLines { mapView.addOverlay(line, level: .aboveLabels) }
    }

    /// A waiting stroke's renderer, or `nil` when this polyline is not one.
    func trailDraftPendingStrokeRenderer(for polyline: MKPolyline, on mapView: MKMapView) -> MKPolylineRenderer? {
        guard traceMap.pendingLines.contains(where: { $0 === polyline }) else { return nil }
        return Self.trailDraftDashedRenderer(for: polyline, on: mapView)
    }
}

extension MapView {
    static let traceButtonSymbol = "hand.draw"
    private static let traceButtonSpacing: CGFloat = 8

    /// Adds the draw button and the canvas its strokes are drawn on,
    /// withdrawn until the maker's screen is up. Before the junction
    /// warnings button, which stands on it.
    func addTraceButton(
        to mapView: MKMapView,
        _ coordinator: Coordinator,
        alignedTo guide: UILayoutGuide
    ) {
        let canvas = TrailStrokeCanvas(frame: mapView.bounds)
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Over the map's own drawing and under every control on it.
        mapView.insertSubview(canvas, at: min(1, mapView.subviews.count))
        coordinator.traceMap.canvas = canvas

        let parts = MapGlassPill.button(
            symbol: Self.traceButtonSymbol,
            label: String(localized: "Draw Route"),
            identifier: "map-draw-route-button"
        ) { [weak coordinator] in
            coordinator?.trailDraftController?.tracing.toggle()
        }
        parts.button.configuration?.baseForegroundColor = .label
        parts.button.accessibilityHint = String(
            localized: "Draw on the map with one finger to add a route that follows the paths under it."
        )
        coordinator.traceMap.glass = parts.glass
        coordinator.traceMap.button = parts.button
        coordinator.traceMap.clearance = placeInCreditLineSlot(parts.glass, on: mapView, coordinator, alignedTo: guide)
        coordinator.applyCreditLineClearance()
    }

    /// The junction warnings button's place on the draw button.
    func junctionButtonConstraint(_ junction: UIView, onTraceButtonOf coordinator: Coordinator) -> NSLayoutConstraint? {
        coordinator.traceMap.glass.map { glass in
            junction.bottomAnchor.constraint(equalTo: glass.topAnchor, constant: -Self.traceButtonSpacing)
        }
    }
}
#endif
