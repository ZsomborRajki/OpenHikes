//
//  PhotoZoomPageTests.swift
//  OpenHikesTests
//
//  One zoomable photograph: how it is laid out, how far in it goes, and what
//  keeps the hiker's zoom and what drops it — see ``PhotoZoomScrollView``. The
//  pinch itself is `UIScrollView`'s and a UI test's.
//

@testable import OpenHikes
import RealModule
import Testing
import UIKit

@MainActor
@Suite("Photo zoom page")
struct PhotoZoomPageTests {
    private static let portrait = CGRect(x: 0, y: 0, width: 400, height: 800)
    private static let photo = PhotoGallerySource.hike(UUID())

    /// A 4:3 picture `width` pixels across.
    private static func picture(_ width: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: width * 3 / 4)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in /* blank */ }
    }

    private static func page(showing image: UIImage, of source: PhotoGallerySource = photo) -> PhotoZoomScrollView {
        let page = PhotoZoomScrollView(frame: portrait)
        page.show(image, of: source)
        page.layoutIfNeeded()
        return page
    }

    @Test("a photograph opens whole, in the middle of the page")
    func opensWhole() {
        let page = Self.page(showing: Self.picture(800))

        #expect(!page.isZoomed)
        #expect(page.contentSize == CGSize(width: 400, height: 300))
        #expect(page.contentInset.top == 250)
        #expect(page.contentInset.bottom == 250)
        #expect(!page.panGestureRecognizer.isEnabled, "a swipe is the pager's and a drag down puts it away")
    }

    /// A 48-megapixel photograph has more to see than four screens' worth, and
    /// a small one still answers a pinch.
    @Test("a photograph goes in as far as it has pixels for, and never less than four times")
    func maximumZoom() {
        #expect(Self.page(showing: Self.picture(400)).maximumZoomScale == PhotoZoomScrollView.leastMaximumScale)
        #expect(Self.page(showing: Self.picture(8000)).maximumZoomScale > PhotoZoomScrollView.leastMaximumScale)
    }

    /// The page opens on the strip's thumbnail, and a hiker can have pinched
    /// it before the full picture lands.
    @Test("the full picture landing keeps the hiker's zoom, and another photograph does not")
    func keepsTheZoom() {
        let page = Self.page(showing: Self.picture(200))
        page.setZoomScale(2, animated: false)
        #expect(page.isZoomed)
        #expect(page.panGestureRecognizer.isEnabled, "a zoomed photograph is moved about")

        page.show(Self.picture(800), of: Self.photo)
        page.layoutIfNeeded()
        #expect(page.zoomScale.isApproximatelyEqual(to: 2, absoluteTolerance: 0.001))

        page.show(Self.picture(800), of: .hike(UUID()))
        page.layoutIfNeeded()
        #expect(!page.isZoomed)
    }

    @Test("a phone turned on its side fits the photograph to it again")
    func refitsOnRotation() {
        let page = Self.page(showing: Self.picture(800))
        page.setZoomScale(3, animated: false)

        page.frame = CGRect(x: 0, y: 0, width: 800, height: 400)
        page.layoutIfNeeded()

        #expect(!page.isZoomed)
        #expect(page.contentSize.height.isApproximatelyEqual(to: 400, absoluteTolerance: 0.01))
        #expect(page.contentInset.top == 0)
    }

    @Test("showing the same picture again changes nothing")
    func sameAgain() {
        let image = Self.picture(800)
        let page = Self.page(showing: image)

        #expect(!page.show(image, of: Self.photo))
        #expect(page.show(Self.picture(800), of: Self.photo))
    }

    /// The stage flies a picture of its own, so a page that went on drawing
    /// would be a second one on screen.
    @Test("every page stands empty while a photograph is in the air, a new one too")
    func pagesStandEmpty() {
        let pages = PhotoGalleryPages()
        let first = Self.page(showing: Self.picture(800))
        pages.add(first)
        pages.areEmptied = true
        let late = Self.page(showing: Self.picture(800), of: .hike(UUID()))
        pages.add(late)
        #expect(first.picture.isHidden)
        #expect(late.picture.isHidden)

        pages.areEmptied = false
        #expect(!first.picture.isHidden)
        #expect(!late.picture.isHidden)
    }

    @Test("the photograph in the air is told of the full picture, by the page that has it")
    func reportsItsPicture() {
        let pages = PhotoGalleryPages()
        var reported: [PhotoGallerySource] = []
        pages.onPicture = { source, _ in reported.append(source) }
        let page = Self.page(showing: Self.picture(200))

        pages.add(page)
        page.show(Self.picture(800), of: Self.photo)
        pages.pictureDidChange(in: page)

        #expect(reported == [Self.photo, Self.photo])
    }

    @Test("a photograph zoomed into and swiped past is whole again on the way back")
    func zoomsOutBehindTheHiker() {
        let pages = PhotoGalleryPages()
        let left = Self.page(showing: Self.picture(800))
        let current = Self.page(showing: Self.picture(800), of: .hike(UUID()))
        pages.add(left)
        pages.add(current)
        left.setZoomScale(3, animated: false)
        current.setZoomScale(3, animated: false)

        if let source = current.source { pages.settle(on: source) }

        #expect(!left.isZoomed)
        #expect(current.isZoomed, "the one on screen is the hiker's")
    }
}
