//
//  PhotoGalleryFlight.swift
//  OpenHikes
//
//  The arithmetic of a photograph flying between its tile and the full screen
//  — see ``PhotoGalleryStageController``, which moves the views.
//
//  Apart from the views so a suite can ask it the questions a gesture cannot
//  be made to ask: where a picture of these proportions comes to rest, how far
//  a drag has taken it, and whether letting go there sends it home.
//

import CoreGraphics

/// Where a flying photograph goes, and when a dragged one is let go of.
nonisolated enum PhotoGalleryFlight {
    /// How long a photograph takes to fly, either way. Short, because the
    /// flight is how the hiker sees where they went rather than something to
    /// wait for, and Apple Maps' own takes about this.
    static let duration = 0.35
    /// How much of the spring is taken out of a flight: enough that it
    /// settles rather than bounces.
    static let damping: CGFloat = 0.88
    /// How long a gallery with no tile to fly to takes to fade.
    static let fadeDuration = 0.22
    /// How long the photograph in the air takes to give way to the one drawn
    /// under it, in the page or in the tile. They are the same picture in the
    /// same place, so this only covers the frame the other one takes to draw.
    static let handoverDuration = 0.1

    /// How far down a photograph has to be dragged to be let go of, as a share
    /// of the screen's height.
    static let dismissalShare: CGFloat = 0.14
    /// A flick this fast, in points a second, lets go of it however short the
    /// drag was.
    static let dismissalVelocity: CGFloat = 700
    /// How small a drag makes the photograph, once it has gone the whole way.
    static let smallestDragScale: CGFloat = 0.6
    /// The share of the screen's height at which a drag has gone the whole way.
    static let fullDragShare: CGFloat = 0.5

    /// How much of the bars is left that far along a drag. Gone early: they
    /// are about a photograph the hiker is putting away.
    static func barsAlpha(at progress: CGFloat) -> CGFloat {
        max(0, 1 - progress * barsFadeRate)
    }

    private static let barsFadeRate: CGFloat = 4

    /// The rect a picture of `size` takes in `bounds`, whole and centered.
    static func fittedRect(for size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(
            x: bounds.midX - fitted.width / 2,
            y: bounds.midY - fitted.height / 2,
            width: fitted.width,
            height: fitted.height
        )
    }

    /// How far along a drag `translation` points down is: none of the way for
    /// one that went up, all of it from half the screen on.
    static func dragProgress(_ translation: CGFloat, in height: CGFloat) -> CGFloat {
        guard height > 0 else { return 0 }
        return min(max(translation / (height * fullDragShare), 0), 1)
    }

    /// How large the photograph is drawn that far along a drag.
    static func dragScale(at progress: CGFloat) -> CGFloat {
        1 - progress * (1 - smallestDragScale)
    }

    /// Whether letting go of a drag here closes the gallery. A drag on its way
    /// back up does not, however far down it had gone: the hiker changed
    /// their mind.
    static func endsGallery(translation: CGFloat, velocity: CGFloat, in height: CGFloat) -> Bool {
        guard translation > 0, velocity > -dismissalVelocity / 2 else { return false }
        return velocity > dismissalVelocity || translation > height * dismissalShare
    }
}
