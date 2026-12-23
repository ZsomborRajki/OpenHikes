//
//  PushedScreenReport.swift
//  OpenHikes
//
//  Tells the map's controllers whether a screen is pushed over the sheet, and
//  whether that screen is the trail maker.
//
//  A modifier of its own and not two `onChange`s in `MapSheet`'s body, because
//  an `onChange(of:)` reads its value in the body it is attached to. Every push
//  would then be a pass of the body that builds the `NavigationStack`, and one
//  that changes the selection too would update the stack twice in a frame:
//  see *The map screen* in `AGENTS.md`.
//

import SwiftUI

struct PushedScreenReport: ViewModifier {
    var presentation: SheetPresentation
    var photoCapture: PhotoCaptureController
    var photoPins: PhotoMapPinController
    var placePins: TrailPlacePinController
    var trailMaker: TrailDraftController

    func body(content: Content) -> some View {
        content
            // Reported as a function of the path and not as a pop event. A pushed
            // screen's `onDisappear` arrives only once the pop's animation is over,
            // which would leave the camera pill and the photo pins up, taking taps,
            // for the whole of it. An abandoned back-swipe recomputes to the same
            // answer.
            .onChange(of: presentation.hasPushedScreen, initial: true) { _, isPushed in
                photoCapture.setHostScreenPresent(isPushed)
                photoPins.setHostScreenPresent(isPushed)
                placePins.setHostScreenPresent(isPushed)
                // The inverse of the same signal, which keeps the maker's pill and the
                // camera's out of each other's way.
                trailMaker.setHostScreenPresent(isPushed)
            }
            // Asked separately, because a hike pushed over the maker would leave
            // the map taking waypoints for a screen nobody is looking at.
            .onChange(of: presentation.isTrailDraftPresented, initial: true) { _, isDrafting in
                trailMaker.setEditing(isDrafting)
            }
    }
}
