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

/// The scrub-highlight location, held in a reference type so it can be updated at
/// drag frequency *without* re-rendering any SwiftUI view. The map observes it
/// directly and moves a single annotation.
@Observable
final class RouteHighlight {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Written only through ``move(to:)``, which is what keeps a repeat position
    /// from waking the map — see there.
    private(set) var coordinate: CLLocationCoordinate2D?
    /// Counts the times the pin was asked for, so that a screen can take off
    /// the one it placed and no other's — see ``clear(placedAt:)``. Every
    /// asking counts, a repeat position too: it is who asked last that owns
    /// the pin, wherever it stands. Nothing observes it.
    @ObservationIgnored private(set) var revision = 0

    /// Moves the highlight, or clears it with `nil`, and notifies the map only
    /// when that actually changes where the pin belongs.
    ///
    /// `CLLocationCoordinate2D` isn't `Equatable`, so Observation can't filter
    /// a repeat write the way it does for `Double` and friends — it has to be
    /// compared here. It matters most on the hot path this type exists for:
    /// scrubbing the elevation chart interpolates positions along route
    /// segments, and repeated drag samples at the same distance would otherwise
    /// re-register the map coordinator's observation through a `Task` hop for
    /// no movement.
    ///
    /// Guarding here rather than at each call site is deliberate: the write
    /// sites are spread across the detail view's scrub, its auto-follow updates
    /// and its toggles, and a missed guard is invisible until someone profiles
    /// a drag.
    ///
    /// - Returns: What names this asking — see ``clear(placedAt:)``.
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

    /// Takes the pin off, if it is still the one asked for at `revision`.
    ///
    /// For a screen that places the pin while it is up and is not the hike's
    /// own (``WalkSummaryView``): leaving, it takes its pin with it, and
    /// leaves one a screen has asked for since.
    func clear(placedAt revision: Int?) {
        guard let revision, revision == self.revision else { return }
        move(to: nil)
    }
}

/// The stretches of the drawn route a finished walk covered, held in a
/// reference type for the reason ``RouteHighlight`` is: the map observes it
/// directly and adds or removes a handful of polylines, and no SwiftUI view
/// re-renders for it.
///
/// Set by a walk's summary for as long as it is up (``WalkSummaryView``), and
/// cleared when it closes and when the selection changes — a covered stretch
/// belongs to the route it was drawn over.
@Observable
final class WalkHighlight {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Bumped on every change. The coordinator observes this one `Int` and
    /// reads ``segments`` inside the same pass, so a `[[CLLocationCoordinate2D]]`
    /// — not `Equatable`, and so not filtered by Observation — is never the
    /// thing being tracked.
    private(set) var revision = 0
    @ObservationIgnored private(set) var segments: [[CLLocationCoordinate2D]] = []

    /// - Returns: The revision the stretches were shown at, which says whose
    ///   they are — see ``clear(shownAt:)``.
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

    /// Takes the stretches off the map if they are still the ones shown at
    /// `revision`, and leaves them if something has shown its own since.
    ///
    /// A summary takes its stretches with it when it goes. A turn of the
    /// phone builds the summary again in the other host, and the one going
    /// may go after the new one has drawn: cleared whoever they were, the
    /// map lost the stretches of a summary still on screen.
    func clear(shownAt revision: Int?) {
        guard let revision, revision == self.revision else { return }
        clear()
    }
}

nonisolated extension WalkHighlight {
    /// The covered `ranges` of a route as drawable stretches — see
    /// ``RouteProfile/stretches(covering:)``, which also splits a range at
    /// every pause inside it, so the line never runs across a drive.
    ///
    /// `@concurrent` because a route is twenty thousand points on a long
    /// hike and this walks the part of it that was covered; the button that
    /// asks for it awaits the answer.
    @concurrent
    static func segments(
        covering ranges: [ClosedRange<Double>],
        along profile: RouteProfile
    ) async -> [[CLLocationCoordinate2D]] {
        ranges.flatMap(profile.stretches(covering:))
    }
}

/// The sheet's live top edge (global Y), held in a reference type so the sheet can
/// update it at drag frequency *without* re-rendering any SwiftUI view. The map
/// observes it directly and repositions the "my location" button.
@Observable
final class SheetMetrics {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    var topY: CGFloat = 0

    /// Where the sheet comes to rest at its middle detent.
    ///
    /// Learned by watching the sheet rather than computed from the screen,
    /// because there is no fraction that works: the system's medium detent
    /// rests 43% of the way down an iPhone 17 Pro and 48% down an iPhone 14
    /// Pro Max, and the gap between those is wider than the room the "my
    /// location" button needs above it. A guess is therefore either too low to
    /// be useful or low enough to push the button behind the sheet.
    ///
    /// `nil` until the sheet has been seen resting there — the map falls back
    /// to keeping the button clear of the status bar until then.
    private(set) var middleRestY: CGFloat?

    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private var lastReportAt: Date?
    @ObservationIgnored private var awaitingMiddleRest = true

    /// Longer than a stutter, shorter than a pause a hand would make. Only
    /// used to tell "the sheet is sitting still" from "the sheet is moving".
    private static let restGap: TimeInterval = 0.2

    /// Whether the reading now standing in ``topY`` was taken while the sheet
    /// was committed to the middle detent — which is what makes it a candidate
    /// resting place for that detent rather than for some other height.
    @ObservationIgnored private var lastReportWasAtMiddleDetent = false

    init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    /// Reports the sheet's top edge, and whether the sheet is currently
    /// committed to its middle detent.
    ///
    /// Doubles as where ``middleRestY`` is learned. A drag reports at display
    /// rate, so a gap between two reports means the sheet stopped in between —
    /// and if it stopped while committed to the middle detent, the value it
    /// stopped at is that detent's resting place. The detent binding can't
    /// answer this on its own: it stays on the middle detent for the whole
    /// drag towards the large one and only changes when the drag is released.
    ///
    /// **"If it stopped while committed to the middle detent" is a claim about
    /// the reading being recorded, not about the one that reveals the gap** —
    /// and that is the half that was missing. The value learned here is the one
    /// already standing in ``topY``, so what has to be true of the middle
    /// detent is true of *that* report, not of the report arriving now.
    ///
    /// Without the distinction, any height the sheet sat at in silence became a
    /// candidate the moment the detent flipped. The case that found it: a
    /// full-height photo viewer reports its geometry once and then says nothing
    /// until it is dismissed, and dismissing it sends the sheet to its middle
    /// detent — so the first frame of that animation arrived seconds after the
    /// last report, with the detent already committed, and recorded the full
    /// height being left behind as the middle detent's resting place.
    ///
    /// Learned once per visit, so a hand pausing mid-drag isn't mistaken for
    /// the sheet resting.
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

    /// Re-arms the learning above whenever the sheet commits to a detent, so
    /// the resting place is measured again after every visit — it moves with
    /// rotation, and with anything else that changes the sheet's height.
    func detentCommitted(toMiddle: Bool) {
        awaitingMiddleRest = toMiddle
    }

    /// Forgets the sheet: there isn't one over the map any more.
    ///
    /// Called when the contents move into ``MapSidePanel`` — landscape, where
    /// nothing reports a top edge at all. Without this the last portrait
    /// reading survives the rotation, and it is a plausible one: a value that
    /// still lands on the (now much shorter) map is followed rather than
    /// refused, which parks the "my location" button against a sheet that is no
    /// longer there. Zeroing it puts the map back on the fallback it uses
    /// before the sheet has ever reported, and re-arms the learning so the
    /// resting height is measured again on the way back to portrait.
    func withdraw() {
        lastReportAt = nil
        lastReportWasAtMiddleDetent = false
        awaitingMiddleRest = true
        if middleRestY != nil { middleRestY = nil }
        if topY != 0 { topY = 0 }
    }
}

/// One-shot map commands the UI issues: the detail view's Zoom button, a
/// search result, and recording's follow request. Held in a reference type the
/// map observes directly, so triggering one doesn't re-render any SwiftUI
/// view. `fitRouteRequest` is a token — bumping it asks the map to re-fit the
/// current route into view.
@Observable
final class MapController {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    private(set) var fitRouteRequest: Int = 0
    private(set) var showRegionRequest: Int = 0
    private(set) var followUserRequest: Int = 0
    private(set) var region: MKCoordinateRegion?
    /// A spot to bring into view at the zoom the map is at, or `nil` when the
    /// last request was a ``region`` — see ``reveal(_:)``.
    private(set) var revealedSpot: CLLocationCoordinate2D?

    /// Ask the map to zoom to fit the currently drawn route.
    func fitToRoute() { fitRouteRequest += 1 }

    /// Ask the map to zoom to a region (e.g. a search result).
    func show(_ region: MKCoordinateRegion) {
        self.region = region
        revealedSpot = nil
        showRegionRequest += 1
    }

    /// Ask the map to bring `coordinate` out from under whatever is drawn
    /// over it, at the zoom it is at — or to stay put when it is already in
    /// view.
    ///
    /// What a screen opened from a pin on the map wants: the pin was tapped
    /// where the hiker could see it, and the sheet rising to make room may
    /// have covered it. Zooming in as well would be answering a question
    /// nobody asked, and Back would find every pin around it off screen.
    /// The same request token as ``show(_:)``, because the two are one kind
    /// of camera move and the map's file has no room for another observation
    /// — see `MapCoordinator+RouteFitting.swift`.
    func reveal(_ coordinate: CLLocationCoordinate2D) {
        region = nil
        revealedSpot = coordinate
        showRegionRequest += 1
    }

    /// Ask the map to follow the user until they pan away.
    func followUser() {
        followUserRequest += 1
    }

    /// Ask the map to frame the spot a photograph was taken.
    ///
    /// Close enough to see the bend in the trail it was taken from, which is
    /// the one thing a *Show on map* is for. Both galleries frame it the same
    /// way — the hiker's own and a stranger's — because a picture is a picture
    /// and two spans would make the same tap mean two things.
    func showPhotoSpot(_ coordinate: CLLocationCoordinate2D) {
        show(
            MKCoordinateRegion(
                center: coordinate,
                latitudinalMeters: Self.photoSpotSpanMeters,
                longitudinalMeters: Self.photoSpotSpanMeters
            )
        )
    }

    /// Ask the map to frame a line that is not a hike's — the one the trail
    /// maker is drawing.
    ///
    /// ``fitToRoute()`` cannot answer this: it fits the *selected hike's*
    /// overlay, which while a trail is being drawn is a different line or no
    /// line at all. A hiker who leaves a half-drawn trail, looks at another
    /// walk and comes back needs the camera to be where their points are, and
    /// this is what takes it there.
    ///
    /// Does nothing for an empty line, which is the ordinary case: a maker
    /// opened on nothing should leave the camera exactly where the hiker was
    /// looking, because that is where they are about to put their first point.
    ///
    /// A single point gets a fixed span rather than a fitted one — a line of
    /// one coordinate has no extent, and `MKMapRect` would frame the whole
    /// world or nothing at all.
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
        // MapKit's own union rather than four `min`/`max`es over latitude and
        // longitude, because those are wrong across the antimeridian and this
        // is: `MKMapPoint` is already projected, so the rect it unions is the
        // rect the map draws.
        var points = coordinates
        let bounds = MKPolyline(coordinates: &points, count: points.count)
            .boundingMapRect
        var framed = MKCoordinateRegion(bounds)
        // Room around the line, so the two end pins are inside the frame rather
        // than on its edge — a pin is drawn above its coordinate and would
        // otherwise sit half off the top of the map.
        framed.span.latitudeDelta *= Self.drawnLinePadding
        framed.span.longitudeDelta *= Self.drawnLinePadding
        show(framed)
    }

    /// Also the closest *Add Place* zooms in to — see
    /// `MapPlacePlacement.swift`.
    static let photoSpotSpanMeters: CLLocationDistance = 500
    private static let lonePointSpanMeters: CLLocationDistance = 1000
    private static let drawnLinePadding: Double = 1.4
}
