//
//  MapState.swift
//  OpenHikes
//
//  Reference-type state observed directly by the map (not via SwiftUI), so
//  drag/scrub-frequency updates never re-render a SwiftUI view.
//

import Foundation
import MapKit
import OpenHikesData

/// The scrub highlight's place, written at drag frequency. The map observes it
/// directly and moves a single annotation.
@Observable
final class RouteHighlight {
    nonisolated deinit { /* intentionally empty */ }

    private(set) var coordinate: CLLocationCoordinate2D?
    /// Counts the times the pin was asked for, a repeat position included: who
    /// asked last owns the pin, wherever it stands.
    @ObservationIgnored private(set) var revision = 0

    /// Moves the highlight, or clears it with `nil`.
    ///
    /// `CLLocationCoordinate2D` isn't `Equatable`, so Observation cannot filter a
    /// repeat write as it does for `Double`. Compared here and not at the call
    /// sites, where a missed guard would not show: a scrub writes the same
    /// position over and over, and each would wake the map for no movement.
    ///
    /// - Returns: What names this asking, for ``clear(placedAt:)``.
    @discardableResult func move(to coordinate: CLLocationCoordinate2D?) -> Int {
        revision += 1
        switch (self.coordinate, coordinate) {
        case (nil, nil): break
        case let (current?, next?)
            where current.latitude == next.latitude && current.longitude == next.longitude: break
        default: self.coordinate = coordinate
        }
        return revision
    }

    /// Takes the pin off, if it is still the one asked for at `revision`. A
    /// screen leaving takes its own pin and no other's.
    func clear(placedAt revision: Int?) {
        guard let revision, revision == self.revision else { return }
        move(to: nil)
    }
}

/// The stretches of the drawn route a finished walk covered, set by its
/// summary (``WalkSummaryView``) for as long as that is up. Observed by the map
/// alone.
@Observable
final class WalkHighlight {
    nonisolated deinit { /* intentionally empty */ }

    /// Bumped on every change, and what the coordinator observes: ``segments`` is
    /// not `Equatable`, so Observation would not filter it.
    private(set) var revision = 0
    @ObservationIgnored private(set) var segments: [[CLLocationCoordinate2D]] = []

    /// - Returns: The revision the stretches were shown at, for
    ///   ``clear(shownAt:)``.
    @discardableResult func show(_ segments: [[CLLocationCoordinate2D]]) -> Int {
        self.segments = segments
        revision += 1
        return revision
    }

    func clear() {
        guard !segments.isEmpty else { return }
        segments = []
        revision += 1
    }

    /// Takes the stretches off if they are still the ones shown at `revision`. A
    /// turn of the phone builds the summary again in the other host, and the one
    /// going may go after the new one has drawn.
    func clear(shownAt revision: Int?) {
        guard let revision, revision == self.revision else { return }
        clear()
    }
}

nonisolated extension WalkHighlight {
    /// The covered `ranges` of a route as drawable stretches, split at every
    /// pause: see ``RouteProfile/stretches(covering:)``. `@concurrent`, because a
    /// long hike is twenty thousand points.
    @concurrent
    static func segments(
        covering ranges: [ClosedRange<Double>],
        along profile: RouteProfile
    ) async -> [[CLLocationCoordinate2D]] {
        ranges.flatMap(profile.stretches(covering:))
    }
}

/// The sheet's live top edge (global Y), written at drag frequency. The map
/// observes it directly and places its row of controls by it.
@Observable
final class SheetMetrics {
    nonisolated deinit { /* intentionally empty */ }

    var topY: CGFloat = 0

    /// Where the sheet comes to rest at its middle detent, or `nil` until it has
    /// been seen there. Learned by watching, because no fraction of the screen
    /// works: it is 43% of the way down an iPhone 17 Pro and 48% down an iPhone
    /// 14 Pro Max.
    private(set) var middleRestY: CGFloat?

    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private var lastReportAt: Date?
    @ObservationIgnored private var awaitingMiddleRest = true

    /// Longer than a stutter, shorter than a pause a hand would make: the gap
    /// between reports that says the sheet stood still.
    private static let restGap: TimeInterval = 0.2

    /// Whether the reading in ``topY`` was taken while the sheet was committed to
    /// the middle detent.
    @ObservationIgnored private var lastReportWasAtMiddleDetent = false

    init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    /// Reports the sheet's top edge, and whether the sheet is committed to its
    /// middle detent.
    ///
    /// Also where ``middleRestY`` is learned. A drag reports at display rate, so
    /// a gap between two reports means the sheet stood still, at the value
    /// already in ``topY``. So it is the report *before* the gap that has to be
    /// the middle detent's: the one after it may be the first frame of the sheet
    /// leaving another height, with the detent already committed. Once per visit,
    /// so a hand pausing mid-drag is not taken for the sheet resting.
    func report(topY: CGFloat, atMiddleDetent: Bool) {
        let now = clock()
        defer {
            lastReportAt = now
            lastReportWasAtMiddleDetent = atMiddleDetent
            self.topY = topY
        }
        guard atMiddleDetent, awaitingMiddleRest, lastReportWasAtMiddleDetent else { return }
        guard let lastReportAt, now.timeIntervalSince(lastReportAt) > Self.restGap else { return }
        middleRestY = self.topY
        awaitingMiddleRest = false
    }

    /// Re-arms the learning whenever the sheet commits to a detent, because the
    /// resting place moves with rotation and whatever else changes the height.
    func detentCommitted(toMiddle: Bool) {
        awaitingMiddleRest = toMiddle
    }

    /// Forgets the sheet, when the contents move into ``MapSidePanel``. The last
    /// reading would still land on the shorter map and be followed.
    func withdraw() {
        lastReportAt = nil
        lastReportWasAtMiddleDetent = false
        awaitingMiddleRest = true
        if middleRestY != nil { middleRestY = nil }
        if topY != 0 { topY = 0 }
    }
}

/// One-shot map commands the UI issues, observed by the map alone. Each request
/// is a token: bumping it asks again.
@Observable
final class MapController {
    nonisolated deinit { /* intentionally empty */ }

    private(set) var fitRouteRequest: Int = 0
    private(set) var showRegionRequest: Int = 0
    private(set) var followUserRequest: Int = 0
    private(set) var region: MKCoordinateRegion?
    /// A spot to bring into view at the zoom the map is at, or `nil` when the
    /// last request was a ``region``.
    private(set) var revealedSpot: CLLocationCoordinate2D?

    func fitToRoute() { fitRouteRequest += 1 }

    func show(_ region: MKCoordinateRegion) {
        self.region = region
        revealedSpot = nil
        showRegionRequest += 1
    }

    /// Ask the map to bring `coordinate` out from under whatever is drawn over
    /// it, at the zoom it is at, or to stay put when it is in view: a screen
    /// opened from a pin is no request to zoom.
    func reveal(_ coordinate: CLLocationCoordinate2D) {
        region = nil
        revealedSpot = coordinate
        showRegionRequest += 1
    }

    /// Ask the map to follow the user until they pan away.
    func followUser() {
        followUserRequest += 1
    }

    /// Ask the map to frame the spot a photograph was taken, close enough to see
    /// the bend in the trail.
    func showPhotoSpot(_ coordinate: CLLocationCoordinate2D) {
        show(
            MKCoordinateRegion(
                center: coordinate,
                latitudinalMeters: Self.photoSpotSpanMeters,
                longitudinalMeters: Self.photoSpotSpanMeters
            )
        )
    }

    /// Ask the map to frame a line that is not a hike's: the one the trail maker
    /// is drawing. An empty line leaves the camera where the hiker was looking,
    /// and a single point gets a fixed span, because it has no extent to fit.
    func showDrawnLine(_ coordinates: [CLLocationCoordinate2D]) {
        guard let first = coordinates.first else { return }
        guard coordinates.count > 1 else {
            show(
                MKCoordinateRegion(
                    center: first,
                    latitudinalMeters: Self.lonePointSpanMeters,
                    longitudinalMeters: Self.lonePointSpanMeters
                )
            )
            return
        }
        // MapKit's own union, because a `min` and `max` over longitudes is wrong
        // across the antimeridian.
        var points = coordinates
        let bounds = MKPolyline(coordinates: &points, count: points.count)
            .boundingMapRect
        var framed = MKCoordinateRegion(bounds)
        // Room for the two end pins, which are drawn above their coordinates.
        framed.span.latitudeDelta *= Self.drawnLinePadding
        framed.span.longitudeDelta *= Self.drawnLinePadding
        show(framed)
    }

    /// Also the closest *Add Place* zooms in to.
    static let photoSpotSpanMeters: CLLocationDistance = 500
    private static let lonePointSpanMeters: CLLocationDistance = 1000
    private static let drawnLinePadding: Double = 1.4
}
