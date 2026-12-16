//
//  PhotoGalleryFlightTests.swift
//  OpenHikesTests
//
//  Where a flying photograph comes to rest, and when a dragged one is let go
//  of — see ``PhotoGalleryFlight``. The screen is an iPhone 18 Pro's.
//

import CoreGraphics
@testable import OpenHikes
import RealModule
import Testing

@Suite("Photo gallery flight")
struct PhotoGalleryFlightTests {
    private static let screen = CGRect(x: 0, y: 0, width: 402, height: 874)

    @Test("a photograph comes to rest whole, centered, and as large as the screen allows")
    func fitsTheScreen() {
        let wide = PhotoGalleryFlight.fittedRect(for: CGSize(width: 4000, height: 3000), in: Self.screen)
        #expect(wide.width.isApproximatelyEqual(to: 402, absoluteTolerance: 0.01))
        #expect(wide.height.isApproximatelyEqual(to: 301.5, absoluteTolerance: 0.01))
        #expect(wide.midY.isApproximatelyEqual(to: Self.screen.midY, absoluteTolerance: 0.01))

        let tall = PhotoGalleryFlight.fittedRect(for: CGSize(width: 1000, height: 4000), in: Self.screen)
        #expect(tall.height.isApproximatelyEqual(to: 874, absoluteTolerance: 0.01))
        #expect(tall.midX.isApproximatelyEqual(to: Self.screen.midX, absoluteTolerance: 0.01))
    }

    /// A picture decoded to nothing, or a window not laid out yet, would
    /// otherwise put a NaN in a frame, which UIKit throws on.
    @Test("a picture or a screen of no size gives the screen back rather than a NaN")
    func degenerateSizes() {
        #expect(PhotoGalleryFlight.fittedRect(for: .zero, in: Self.screen) == Self.screen)
        #expect(PhotoGalleryFlight.fittedRect(for: CGSize(width: 4, height: 3), in: .zero) == .zero)
        #expect(PhotoGalleryFlight.dragProgress(100, in: 0) == 0)
    }

    @Test("a drag goes from nothing to all the way at half the screen, and up is nothing")
    func dragProgress() {
        #expect(PhotoGalleryFlight.dragProgress(-200, in: 800) == 0)
        #expect(PhotoGalleryFlight.dragProgress(200, in: 800).isApproximatelyEqual(to: 0.5))
        #expect(PhotoGalleryFlight.dragProgress(400, in: 800) == 1)
        #expect(PhotoGalleryFlight.dragProgress(700, in: 800) == 1)
    }

    @Test("the photograph shrinks along the drag, and the bars are gone well before the end")
    func dragScaleAndBars() {
        #expect(PhotoGalleryFlight.dragScale(at: 0) == 1)
        #expect(PhotoGalleryFlight.dragScale(at: 1).isApproximatelyEqual(to: PhotoGalleryFlight.smallestDragScale))
        #expect(PhotoGalleryFlight.barsAlpha(at: 0) == 1)
        #expect(PhotoGalleryFlight.barsAlpha(at: 0.5) == 0)
    }

    @Test("a drag far enough or fast enough puts the photograph away")
    func endsGallery() {
        #expect(PhotoGalleryFlight.endsGallery(translation: 200, velocity: 0, in: 800))
        #expect(PhotoGalleryFlight.endsGallery(translation: 20, velocity: 1200, in: 800), "a flick")
        #expect(!PhotoGalleryFlight.endsGallery(translation: 60, velocity: 100, in: 800), "let go of too soon")
    }

    @Test("a drag on its way back up keeps the photograph, however far down it had gone")
    func changedTheirMind() {
        #expect(!PhotoGalleryFlight.endsGallery(translation: 400, velocity: -900, in: 800))
        #expect(!PhotoGalleryFlight.endsGallery(translation: -300, velocity: 900, in: 800))
    }
}
