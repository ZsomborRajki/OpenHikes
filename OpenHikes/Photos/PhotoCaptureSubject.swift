//
//  PhotoCaptureSubject.swift
//  OpenHikes
//
//  How a screen offers itself to the map's camera pill: it claims the pill on
//  appear, hands the claim back on disappear, and claims again when its hike or
//  its place changes, or photos would be filed under the last one. See
//  ``PhotoCaptureController`` for the claims.
//

import CoreLocation
import OpenHikesData
import SwiftUI

extension View {
    /// - Parameters:
    ///   - controller: `nil` claims nothing, for a preview or a test.
    ///   - hike: `nil` while there is nothing to attach to: a recording has no
    ///     draft until it starts.
    ///   - place: The place this screen is about, which files a photo under it
    ///     — see ``HikePhoto/placeID``.
    ///   - placeAnchor: See ``PhotoCaptureController/Subject/placeAnchor``.
    ///   - placeRequest: See ``PhotoCaptureController/Subject/placeRequest``.
    ///   - anchor: Evaluated when the photo is handed over, never before.
    func photoCaptureSubject(
        _ controller: PhotoCaptureController?,
        for hike: Hike?,
        place: UUID? = nil,
        placeAnchor: (() -> CLLocationCoordinate2D?)? = nil,
        placeRequest: (() -> Void)? = nil,
        anchor: @escaping PhotoCaptureController.Anchor
    ) -> some View {
        modifier(
            PhotoCaptureSubject(
                controller: controller,
                hike: hike,
                place: place,
                placeAnchor: placeAnchor,
                placeRequest: placeRequest,
                anchor: anchor
            )
        )
    }
}

extension View {
    /// A saved hike's claim on the pill: a photo and a place both go where the
    /// elevation graph says — see ``PhotoTrailAnchor``.
    ///
    /// `tracker` is read only inside the anchors, at the tap: reading it in the
    /// detail screen's body would run that body on every scrub. `profile` is a
    /// closure because the claim is made on appear, before the profile has been
    /// built.
    func trailPhotoCaptureSubject(
        _ controller: PhotoCaptureController?,
        for hike: Hike,
        profile: @escaping () -> RouteProfile?,
        tracker: TrackerState
    ) -> some View {
        photoCaptureSubject(
            controller,
            for: hike,
            placeAnchor: {
                PhotoTrailAnchor.placeCoordinate(
                    profile: profile(),
                    live: tracker.liveMatch,
                    scrubbed: tracker.trackerDistance
                )
            },
            // Without the shutter time: see ``PhotoCaptureController/Anchor``.
            anchor: { _ in
                PhotoTrailAnchor.coordinate(
                    profile: profile(),
                    live: tracker.liveMatch,
                    scrubbed: tracker.trackerDistance
                )
            }
        )
    }
}

private struct PhotoCaptureSubject: ViewModifier {
    let controller: PhotoCaptureController?
    let hike: Hike?
    let place: UUID?
    let placeAnchor: (() -> CLLocationCoordinate2D?)?
    let placeRequest: (() -> Void)?
    let anchor: PhotoCaptureController.Anchor

    func body(content: Content) -> some View {
        // Read here and not in the screen's body: `id` is a column, and every
        // save to the row would draw the screen again.
        content.screenClaim(on: [hike?.id, place]) { depth in
            guard let hike else { return nil }
            return controller?.attach(
                to: hike,
                place: place,
                placeAnchor: placeAnchor,
                placeRequest: placeRequest,
                depth: depth,
                anchor: anchor
            )
        } detach: { token in
            controller?.detach(token: token)
        }
    }
}
