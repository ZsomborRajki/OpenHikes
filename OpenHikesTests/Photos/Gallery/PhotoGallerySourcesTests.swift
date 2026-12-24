//
//  PhotoGallerySourcesTests.swift
//  OpenHikesTests
//
//  Which place on screen a full-screen photograph flies out of and back into,
//  and when there is none — see ``PhotoGallerySources``. The tiles and the
//  gallery are in two windows of the test host's scene, as they are in the
//  app, and neither is ever shown.
//

@testable import OpenHikes
import Testing
import UIKit

@MainActor
@Suite("Photo gallery sources")
struct PhotoGallerySourcesTests {
    private static let photo = PhotoGallerySource.hike(UUID())
    private static let picture = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 3)).image { _ in /* blank */ }

    private let window: UIWindow
    private let galleryWindow: UIWindow
    /// What the gallery asks for a tile's place in.
    private let gallery: UIView
    private let sources = PhotoGallerySources()

    init() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        window = UIWindow(windowScene: scene)
        window.frame = screen
        galleryWindow = UIWindow(windowScene: scene)
        galleryWindow.frame = screen
        gallery = UIView(frame: screen)
        galleryWindow.addSubview(gallery)
    }

    /// A tile at `frame` of a strip that clips what it scrolls away.
    private func tile(
        at frame: CGRect,
        of source: PhotoGallerySource = photo,
        in strip: CGRect = CGRect(x: 0, y: 500, width: 400, height: 100)
    ) -> PhotoGalleryAnchorView {
        let scroll = UIView(frame: strip)
        scroll.clipsToBounds = true
        window.addSubview(scroll)
        let anchor = PhotoGalleryAnchorView(frame: frame)
        scroll.addSubview(anchor)
        anchor.source = source
        anchor.image = Self.picture
        anchor.sources = sources
        return anchor
    }

    @Test("a tile on screen is found, at its place in the gallery's own window")
    func findsATile() {
        let anchor = tile(at: CGRect(x: 20, y: 0, width: 100, height: 100))

        #expect(sources.anchor(for: Self.photo, visibleIn: gallery) === anchor)
        #expect(anchor.visibleFrame(in: gallery) == CGRect(x: 20, y: 500, width: 100, height: 100))
        #expect(sources.anchor(for: .hike(UUID()), visibleIn: gallery) == nil)
    }

    /// The photograph would otherwise fly off the edge of the screen, or into
    /// whatever the tile has scrolled under.
    @Test("a tile mostly scrolled out of its strip is nowhere to fly to")
    func ignoresAHiddenTile() {
        let peeking = tile(at: CGRect(x: 370, y: 0, width: 100, height: 100))
        #expect(peeking.visibleFrame(in: gallery) == nil)
        #expect(sources.anchor(for: Self.photo, visibleIn: gallery) == nil)

        let mostly = tile(at: CGRect(x: 340, y: 0, width: 100, height: 100))
        #expect(
            mostly.visibleFrame(in: gallery) == CGRect(x: 340, y: 500, width: 100, height: 100),
            "its whole self, since that is the size it is drawn at"
        )
    }

    @Test("a tile still drawing a placeholder, or off screen altogether, has nothing to fly")
    func needsAPictureAndAWindow() {
        let anchor = tile(at: CGRect(x: 20, y: 0, width: 100, height: 100))
        anchor.image = nil
        #expect(sources.anchor(for: Self.photo, visibleIn: gallery) == nil)
        #expect(sources.image(for: Self.photo) == nil)

        anchor.image = Self.picture
        #expect(sources.image(for: Self.photo) === Self.picture)
        anchor.removeFromSuperview()
        #expect(sources.anchor(for: Self.photo, visibleIn: gallery) == nil)
    }

    @Test("every place that draws a placeholder for a photograph is found, on screen or not")
    func findsPlaceholders() {
        let strip = tile(at: CGRect(x: 20, y: 0, width: 100, height: 100))
        let place = tile(at: CGRect(x: 900, y: 0, width: 100, height: 100))
        let drawn = tile(at: CGRect(x: 140, y: 0, width: 100, height: 100))
        let other = tile(at: CGRect(x: 260, y: 0, width: 100, height: 100), of: .hike(UUID()))
        for anchor in [strip, place, other] { anchor.image = nil }

        #expect(Set(sources.placeholders(for: Self.photo)) == [strip, place])

        strip.image = drawn.image
        place.image = drawn.image
        #expect(sources.placeholders(for: Self.photo).isEmpty)
    }

    /// A pin's callout stands over a strip that shows the same photograph, and
    /// the one the hiker touched is the one it comes out of.
    @Test("a pin's callout is flown into only when it is what was touched")
    func touchedCalloutWins() {
        let strip = tile(at: CGRect(x: 20, y: 0, width: 100, height: 100))
        let callout = tile(
            at: CGRect(x: 0, y: 0, width: 200, height: 150),
            in: CGRect(x: 100, y: 100, width: 200, height: 150)
        )
        callout.isOnMap = true
        #expect(sources.anchor(for: Self.photo, visibleIn: gallery) === strip)

        sources.willOpen(from: callout)
        #expect(sources.anchor(for: Self.photo, visibleIn: gallery) === callout)

        // Turned to another photograph, the callout no longer draws the one
        // the gallery is on.
        let other = PhotoGallerySource.hike(UUID())
        let next = tile(at: CGRect(x: 140, y: 0, width: 100, height: 100), of: other)
        #expect(sources.anchor(for: other, visibleIn: gallery) === next)

        sources.forgetTouch()
        #expect(sources.anchor(for: Self.photo, visibleIn: gallery) === strip)
    }

    @Test("a tile is told once when its photograph leaves and once when it is back")
    func emptiedOnce() {
        let anchor = tile(at: CGRect(x: 20, y: 0, width: 100, height: 100))
        var told: [Bool] = []
        anchor.onEmptied = { told.append($0) }

        anchor.isEmptied = true
        anchor.isEmptied = true
        anchor.isEmptied = false

        #expect(told == [true, false])
    }
}
