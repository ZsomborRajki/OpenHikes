//
//  MapCoordinator+RouteTap.swift
//  OpenHikes
//
//  A thumb on a line, and which line it was.
//
//  MapKit hit-tests annotations and never overlays, so the lines need a
//  recognizer of the app's own. One for all of them, because they would all
//  recognize the same tap, and where lines cross a tap would open two hikes.
//
//  They are asked in the order they are drawn, top down: the hiker's selected
//  route, the open preview's line, the library's, the other shared hikes'.
//  Each kind keeps the part that knows what it is, in
//  `MapCommunityRoutes.swift` and `MapLibraryLines.swift`. While the trail
//  maker is up a tap opens no hike: see `MapTrailDraftSelection.swift`.
//
//  Only stretches whose bounds meet the ground under the tap are projected.
//  Even a hit on a long route needs very little of it at walking scale.
//

import MapKit
import OpenHikesShared
import UIKit

/// Which line a tap landed on.
enum RouteTapTarget: Equatable {
    /// A published hike.
    case communityListing(CommunityListing)
    /// The selected hike's route.
    case drawnRoute
    /// One of the hiker's own hikes that is not selected.
    case libraryHike(UUID)

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.communityListing(left), .communityListing(right)): left.id == right.id
        case let (.libraryHike(left), .libraryHike(right)): left == right
        case (.drawnRoute, .drawnRoute): true
        default: false
        }
    }
}

extension MapView.Coordinator: UIGestureRecognizerDelegate {
    /// How far from a line a tap may land and still count, in screen points:
    /// about a fingertip, whatever the line, and wider than any line is.
    static let lineTapTolerancePoints: CGFloat = 22

    func installRouteTap(on mapView: MKMapView) {
        let recognizer = UITapGestureRecognizer(
            target: self,
            action: #selector(handleRouteTap(_:))
        )
        // Alongside MapKit's own recognizers: a tap that hits no line still has
        // to do what a tap on the map does, such as dismissing a callout.
        recognizer.delegate = self
        // This recognizer observes and never consumes. It recognizes every tap
        // on the map, and with either of these left at its default of true that
        // would cancel the touch in the view under it, so a pin's callout would
        // not open, or hold every `touchesEnded` back.
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        routeTapRecognizer = recognizer
        mapView.addGestureRecognizer(recognizer)
    }

    func gestureRecognizer(
        _: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
    ) -> Bool {
        true
    }

    /// Whether a recognizer hears of a touch at all: not of one that comes down
    /// on a control, which is the control's to the end. Asked this early because
    /// a finger may drift off its button before it counts as a press.
    ///
    /// The finger that draws a route asks for itself as it comes down, because
    /// MapKit's recognizers wait for that one to fail.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let mapView = recognizer.view as? MKMapView else { return true }
        if recognizer is TrailStrokeRecognizer { return true }
        return !views(from: touch.view, upTo: mapView).contains(where: isControl)
    }

    /// The tap waits for MapKit's own double tap and for the maker's press that
    /// drops a pin.
    ///
    /// A single tap and the first half of a double tap are the same touch, so
    /// without the wait, zooming in on a line would open it. The price is that a
    /// tap on a line is answered a double-tap interval later. A finger that
    /// pressed long enough to drop a pin is a tap too once it lifts, and would
    /// close the card the press opened; that wait costs nothing.
    ///
    /// Asked here and not set up in ``installRouteTap(on:)``, because MapKit
    /// builds its recognizers lazily and has no double tap to name by then.
    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldRequireFailureOf other: UIGestureRecognizer
    ) -> Bool {
        guard recognizer === routeTapRecognizer else { return false }
        if other is TrailDraftPinDropRecognizer { return true }
        guard let tap = other as? UITapGestureRecognizer else { return false }
        return tap.numberOfTapsRequired > 1
    }

    /// Whether `other`, a recognizer that is not this map's own, has to wait for
    /// one of this map's: only for the finger that draws a route, in
    /// `MapTrailDraftTracing.swift`.
    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        mustWaitForTraceStroke(other, behind: recognizer)
    }

    /// Whether a recognizer on this map may start: a ``MapPressDrag`` only over
    /// what it takes hold of. The maker's two presses split the map between
    /// them, a stop to one and open map or a line to the other, and the second
    /// also drops *Places Around Trail*'s pin. With neither screen up, neither
    /// begins.
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let mapView = recognizer.view as? MKMapView else { return true }
        let point = recognizer.location(in: mapView)
        // A finger that paused along the line it is drawing takes hold of no
        // stop and drops no pin.
        if isTracingStroke, recognizer is MapPressDrag || recognizer is TrailDraftPinDropRecognizer {
            return false
        }
        if let press = recognizer as? MapPressDrag { return press.mayBegin(point, mapView) }
        if recognizer is TrailDraftPinDropRecognizer {
            return mayDropTrailDraftPin(at: point, in: mapView)
        }
        // The finger that draws a route asks where it may begin as it comes
        // down: see ``TrailStrokeRecognizer``.
        return true
    }

    @objc func handleRouteTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended,
              let mapView = recognizer.view as? MKMapView
        else { return }
        let point = recognizer.location(in: mapView)
        // While the maker is up, a tap means what the maker says and nothing
        // else, or it would do two things.
        if handleTrailDraftTap(at: point, in: mapView) { return }
        // While *Offline Maps* is up, a tap inside a country chooses it.
        if handleCountryOutlineTap(at: point, in: mapView) {
            HapticMoment.targetHit.play()
            return
        }
        let target = routeTapTarget(at: point, in: mapView)
        // Only a hit: a tap on open map is no failed gesture.
        if target != nil { HapticMoment.targetHit.play() }
        switch target {
        case .drawnRoute: drawnRouteTap?.open()
        case let .libraryHike(hikeID): libraryMap.library?.open(hikeID: hikeID)
        case let .communityListing(listing): community?.open(listing)
        case nil: break
        }
    }

    // MARK: - What a touch means while the maker is up
    // What a tap and a press do there is in `MapTrailDraftSelection.swift`. The
    // maker suspends the lines, not the views over the map: a shared hike's pin
    // still opens its callout, and Back returns to the draft.

    /// The ends of the leg of the drawn line a tap landed on, if any. Measured
    /// against the polylines on the map, which are what the hiker aimed at, and
    /// the nearest wins where a trail doubles back.
    func trailDraftLeg(at point: CGPoint, in mapView: MKMapView) -> TrailLegEnds? {
        guard trailDraftController?.isEditing == true,
              let index = nearestLine(to: point, among: trailDraftOverlays, in: mapView),
              trailDraftLegs.indices.contains(index) else { return nil }
        return trailDraftLegs[index].ends
    }

    /// The index of the line a tap at `point` landed on, the nearest within
    /// ``lineTapTolerancePoints`` and the earlier of two as near, or `nil`.
    func nearestLine(to point: CGPoint, among lines: [MKPolyline], in mapView: MKMapView) -> Int? {
        guard !lines.isEmpty else { return nil }
        let ground = Self.groundUnderTap(at: point, in: mapView)
        var projected: [[CGPoint]] = []
        var owners: [Int] = []
        for (index, line) in lines.enumerated() where Self.mayMeet(line.boundingMapRect, ground) {
            Self.forEachStretch(of: line, near: ground) { legs in
                projected.append(Self.points(of: line, along: legs, in: mapView))
                owners.append(index)
            }
        }
        let nearest = RouteHitTest.nearest(to: point, among: projected, tolerance: Self.lineTapTolerancePoints)
        return nearest.map { owners[$0] }
    }

    /// Project a shared endpoint once, but never join across a skipped
    /// block. That would make a tappable shortcut across a detour.
    private static func forEachStretch(
        of line: MKPolyline,
        near ground: MKMapRect,
        _ visit: (Range<Int>) -> Void
    ) {
        guard line.pointCount > 0 else { return }
        if ground.contains(line.boundingMapRect) {
            visit(0..<(line.pointCount - 1))
            return
        }
        var stretch: Range<Int>?
        RouteLineBlock.forEach(in: line) { block in
            if mayMeet(block.bounds, ground) {
                let start = stretch?.lowerBound ?? block.legs.lowerBound
                stretch = start..<block.legs.upperBound
            } else if let legs = stretch {
                visit(legs)
                stretch = nil
            }
        }
        if let stretch { visit(stretch) }
    }

    /// The index of the spot a finger at `point` is on, chosen as
    /// ``nearestLine(to:among:in:)`` chooses a line, or `nil`.
    func nearestIndex(to point: CGPoint, among spots: [CLLocationCoordinate2D], in mapView: MKMapView) -> Int? {
        RouteHitTest.nearest(
            to: point,
            among: spots.map { [mapView.convert($0, toPointTo: mapView)] },
            tolerance: Self.lineTapTolerancePoints
        )
    }

    /// A map rectangle holding all the ground within the tolerance of a tap. The
    /// tap is taken to the ground, because `convert(_:toRectTo:)` loses a line
    /// with corners behind a tilted map's camera, or one across the date line.
    private static func groundUnderTap(at point: CGPoint, in mapView: MKMapView) -> MKMapRect {
        let reach = CGRect(origin: point, size: .zero)
            .insetBy(dx: -lineTapTolerancePoints, dy: -lineTapTolerancePoints)
        let center = MKMapPoint(mapView.convert(point, toCoordinateFrom: mapView))
        var ground = MKMapRect(origin: center, size: MKMapSize(width: 0, height: 0))
        for x in [reach.minX, reach.maxX] {
            for y in [reach.minY, reach.maxY] {
                var corner = MKMapPoint(mapView.convert(CGPoint(x: x, y: y), toCoordinateFrom: mapView))
                // The way round the world that is near the tap.
                corner.x = center.x + (corner.x - center.x).remainder(dividingBy: MKMapSize.world.width)
                let far = MKMapPoint(x: max(ground.maxX, corner.x), y: max(ground.maxY, corner.y))
                ground.origin = MKMapPoint(x: min(ground.minX, corner.x), y: min(ground.minY, corner.y))
                ground.size = MKMapSize(width: far.x - ground.minX, height: far.y - ground.minY)
            }
        }
        return ground
    }

    /// Whether two map rectangles touch, either way round the world. Not
    /// `MKMapRect.intersects(_:)`: a line due north has no width, and one across
    /// the date line runs past the edge of the world.
    private static func mayMeet(_ line: MKMapRect, _ ground: MKMapRect) -> Bool {
        let across = (line.midX - ground.midX).remainder(dividingBy: MKMapSize.world.width)
        return abs(across) <= (line.width + ground.width) / 2
            && abs(line.midY - ground.midY) <= (line.height + ground.height) / 2
    }

    /// One polyline's points in the map's own screen space, which the tolerance
    /// is a number in.
    private static func points(of line: MKPolyline, along legs: Range<Int>, in mapView: MKMapView) -> [CGPoint] {
        var coordinates = [CLLocationCoordinate2D](
            repeating: kCLLocationCoordinate2DInvalid,
            count: legs.count + 1
        )
        line.getCoordinates(&coordinates, range: NSRange(location: legs.lowerBound, length: legs.count + 1))
        return coordinates.map { mapView.convert($0, toPointTo: mapView) }
    }

    /// The line a tap at `point` landed on, if any.
    func routeTapTarget(at point: CGPoint, in mapView: MKMapView) -> RouteTapTarget? {
        guard !isTapClaimed(at: point, in: mapView) else { return nil }
        if isTapOnDrawnRoute(at: point, in: mapView) { return .drawnRoute }
        if let previewed = communityListing(forTapAt: point, in: mapView, among: \.line.isPreviewed) {
            return .communityListing(previewed)
        }
        if let hikeID = libraryHikeID(forTapAt: point, in: mapView) { return .libraryHike(hikeID) }
        return communityListing(forTapAt: point, in: mapView) { !$0.line.isPreviewed }
            .map(RouteTapTarget.communityListing)
    }

    /// Whether a tap at `point` landed on the hiker's own drawn route: the whole
    /// line, a pause's gap included.
    func isTapOnDrawnRoute(at point: CGPoint, in mapView: MKMapView) -> Bool {
        guard let routeOverlay else { return false }
        return nearestLine(to: point, among: [routeOverlay], in: mapView) != nil
    }

    /// Whether something on top of the map has a better claim to this tap: a
    /// control, or any annotation.
    func isTapClaimed(at point: CGPoint, in mapView: MKMapView) -> Bool {
        views(at: point, in: mapView).contains { $0 is MKAnnotationView || isControl($0) }
    }

    /// Whether `point` is on a control over the map.
    func isOnControl(at point: CGPoint, in mapView: MKMapView) -> Bool {
        views(at: point, in: mapView).contains(where: isControl)
    }

    /// Whether `point` is on a dot that answers no tap: the hiker's own, or the
    /// one a chart moves along a line.
    func isOnPassiveDot(at point: CGPoint, in mapView: MKMapView) -> Bool {
        views(at: point, in: mapView).contains { view in
            guard let annotation = (view as? MKAnnotationView)?.annotation else { return false }
            return annotation is MKUserLocation || annotation === highlightAnnotation
                || annotation === communityPreviewHighlight
        }
    }

    private func views(at point: CGPoint, in mapView: MKMapView) -> [UIView] {
        views(from: mapView.hitTest(point, with: nil), upTo: mapView)
    }

    /// The views over the map from `innermost` out, because a touch lands on a
    /// label inside a button inside an annotation view.
    private func views(from innermost: UIView?, upTo mapView: MKMapView) -> [UIView] {
        var views: [UIView] = []
        var view = innermost
        while let current = view, current !== mapView {
            views.append(current)
            view = current.superview
        }
        return views
    }

    /// Whether `view` is a control over the map. The app's own are named, because
    /// they are containers and not `UIControl`s, and the padding round their
    /// buttons is theirs too. A new one joins the list.
    private func isControl(_ view: UIView) -> Bool {
        if view is UIControl { return true }
        if view === trackingButton || view === areaSearchControl { return true }
        if view === photoControls || view === attributionView { return true }
        if view === activityCapsule.host { return true }
        if view === flattenButton { return true }
        if view === trailDraftControls || view === traceMap.glass { return true }
        // TipKit draws the card in SwiftUI, none of it a `UIControl`, so the
        // card itself is the claim.
        if view === tipCards.card { return true }
        return false
    }
}
