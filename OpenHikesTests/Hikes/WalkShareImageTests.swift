//
//  WalkShareImageTests.swift
//  OpenHikesTests
//
//  The exported share card: the editor's canvas drawn at the editor's size
//  and a larger pixel scale, so it comes out a fixed width in pixels and the
//  shape the hiker chose — with everything the editor shows on it, which is
//  the point of drawing both with one canvas. The gradient under bare
//  figures, the frost under a card backing and the box pulled back inside
//  its margin are each things `ImageRenderer` has to get right in one pass.
//

import CoreGraphics
import ImageIO
@testable import OpenHikes
import RealModule
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers

@Suite("Walk share image")
struct WalkShareImageTests {
    /// A story's card at the size the editor draws it on a phone.
    private static let canvas = CGSize(width: 360, height: 640)
    private static let margin = canvas.width * WalkShareLayout.edgeMargin

    private static func picture(_ image: PhotoImage) async -> WalkSharePicture {
        await WalkSharePicture.make(from: image)
    }

    /// The card drawn, and how many pixels of it one of the card's points is.
    private static func rendered(
        picture: WalkSharePicture?,
        layout: WalkShareLayout,
        named name: String
    ) throws -> (image: CGImage, scale: CGFloat) {
        let data = try #require(WalkShareImage(
            card: WalkShareFixture.card(),
            picture: picture,
            layout: layout,
            photoFrame: WalkSharePhotoFrame(),
            canvas: canvas
        ).render())
        // Kept in the result bundle, so the picture a change draws can be
        // looked at rather than only measured.
        Attachment.record(data, named: "\(name).jpeg")
        let image = try #require(UIImage(data: data)?.cgImage)
        return (image, CGFloat(image.width) / canvas.width)
    }

    private static func pixel(
        _ rendered: (image: CGImage, scale: CGFloat),
        at point: CGPoint
    ) throws -> (red: Int, green: Int, blue: Int) {
        try #require(WalkShareFixture.pixel(
            in: rendered.image,
            at: CGPoint(x: point.x * rendered.scale, y: point.y * rendered.scale)
        ))
    }

    @Test("the card is a JPEG the export's width, in the shape chosen", arguments: WalkShareFormat.allCases)
    func rendersInTheChosenShape(format: WalkShareFormat) async throws {
        var layout = WalkShareLayout.standard
        layout.format = format
        let card = format.cardSize(fitting: CGSize(width: 370, height: 660))
        let data = try #require(WalkShareImage(
            card: WalkShareFixture.card(),
            picture: await Self.picture(WalkShareFixture.photo()),
            layout: layout,
            photoFrame: WalkSharePhotoFrame(),
            canvas: card
        ).render())
        Attachment.record(data, named: "walk-share-card-\(format.rawValue).jpeg")
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)

        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        #expect(width == Int(format.pixelSize.width))
        #expect(Double(height).isApproximatelyEqual(to: format.pixelSize.height, absoluteTolerance: 1))
    }

    @Test("bare figures stand on a gradient from the edge they are nearer, and hidden ones leave none")
    func scrimUnderBareFigures() async throws {
        let picture = await Self.picture(WalkShareFixture.photo(size: Self.canvas))
        var low = WalkShareLayout.standard
        low.hidden = [.route, .elevation]
        var high = low
        high[.stats].center = .zero
        var none = low
        none.hidden = [.stats, .route, .elevation]
        // Clear of the figures, which are held against the left margin, and
        // of the wordmark in the middle of the bottom band.
        let bottomRight = CGPoint(x: 340, y: 620)
        let topRight = CGPoint(x: 340, y: 20)

        let lowCard = try Self.rendered(picture: picture, layout: low, named: "walk-share-scrim-bottom")
        let highCard = try Self.rendered(picture: picture, layout: high, named: "walk-share-scrim-top")
        let plain = try Self.rendered(picture: picture, layout: none, named: "walk-share-scrim-none")
        let photoBottom = try Self.pixel(plain, at: bottomRight).green
        let photoTop = try Self.pixel(plain, at: topRight).green

        #expect(try Self.pixel(lowCard, at: bottomRight).green < photoBottom - 60, "dark along the bottom edge")
        #expect(abs(try Self.pixel(lowCard, at: topRight).green - photoTop) < 8, "and the top of the picture untouched")
        #expect(try Self.pixel(highCard, at: topRight).green < photoTop - 60, "from the top for figures up there")
        #expect(abs(try Self.pixel(highCard, at: bottomRight).green - photoBottom) < 8)
    }

    @Test("a box stored past the edge is drawn inside the margin, as the editor draws it")
    func clampsAStaleBoxOntoTheCard() async throws {
        // The route box, backed, with its centre on the left edge. Drawn
        // where it was stored it would reach 80 points in; pulled inside the
        // margin it reaches 175.
        var layout = WalkShareLayout.standard
        layout.hidden = [.stats, .elevation]
        layout[.route].center = CGPoint(x: 0, y: 0.5)
        layout.routeStyle = .card
        let card = try Self.rendered(
            picture: await Self.picture(WalkShareFixture.photo(size: Self.canvas)),
            layout: layout,
            named: "walk-share-clamped"
        )
        // Clear of the route's diagonal, which crosses the box's middle.
        let inside = try Self.pixel(card, at: CGPoint(x: 130, y: 260)).green
        let photo = try Self.pixel(card, at: CGPoint(x: 300, y: 260)).green
        let gutter = try Self.pixel(card, at: CGPoint(x: Self.margin / 2, y: 320)).green

        #expect(inside < photo - 25, "the box's backing reaches 130 points in, so it was moved onto the card")
        #expect(abs(gutter - photo) < 8, "and it stops at the margin")
    }

    @Test("a card backing is the picture under it, frosted, wherever the box is")
    func frostIsThePictureUnderTheBox() async throws {
        let split = WalkShareFixture.splitPhoto(left: .red, right: .blue, size: Self.canvas)
        let picture = await Self.picture(split)
        var left = WalkShareLayout.standard
        left.hidden = [.stats, .elevation]
        left.routeStyle = .card
        left[.route].center = CGPoint(x: 0, y: 0.5)
        var right = left
        right[.route].center = CGPoint(x: 1, y: 0.5)
        // Inside the backing's padding, in the box's top outer corner, so
        // clear of the line and far from where the two colours meet.
        let side = (WalkShareRouteBox.naturalSide + WalkShareBacking.cardPadding * 2) * Self.canvas.width
            / WalkShareMetrics.referenceWidth
        let top = Self.canvas.height / 2 - side / 2 + 7

        let onRed = try Self.pixel(
            try Self.rendered(picture: picture, layout: left, named: "walk-share-frost-left"),
            at: CGPoint(x: Self.margin + 7, y: top)
        )
        let onBlue = try Self.pixel(
            try Self.rendered(picture: picture, layout: right, named: "walk-share-frost-right"),
            at: CGPoint(x: Self.canvas.width - Self.margin - 7, y: top)
        )

        #expect(onRed.red > 120 && onRed.red > onRed.blue * 3, "red shows through on the red half: \(onRed)")
        #expect(onBlue.blue > 120 && onBlue.blue > onBlue.red * 3, "and blue on the blue half: \(onBlue)")
        #expect(onRed.red < 235, "under the backing's dark tint")
    }

    /// `casing.opacity(1)` kept the casing's own see-through, so the ring at
    /// the end of the line showed the line and the picture through it.
    @Test("the marks at the route's ends are solid, so nothing shows through them")
    func routeMarksAreSolid() throws {
        let box = WalkShareRouteBox(
            shape: WalkShareFixture.card().shape,
            style: .bare,
            color: .white,
            casing: .black.opacity(WalkShareLineColor.darkCasingOpacity),
            metric: 1
        )
        let renderer = ImageRenderer(content: box.background(.white))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        // The diagonal ends at the bottom right of the square, inset by twice
        // the line's width, inside the bare padding.
        let line: CGFloat = 4.5
        let padding = WalkShareBacking.barePadding
        let end = padding + WalkShareRouteBox.naturalSide - line * 2
        let finish = try #require(WalkShareFixture.pixel(in: image, at: CGPoint(x: end * 2, y: end * 2)))

        #expect(finish.red < 30 && finish.green < 30 && finish.blue < 30, "the casing's black, solid: \(finish)")
    }

    @Test("a box the hiker hid is not on the picture")
    func hiddenBoxesAreNotDrawn() async throws {
        let picture = await Self.picture(WalkShareFixture.photo(size: Self.canvas))
        var layout = WalkShareLayout.standard
        layout.routeStyle = .card
        layout[.route].center = CGPoint(x: 0.5, y: 0.3)
        var hidden = layout
        hidden.hidden = [.stats, .route, .elevation]
        let spot = CGPoint(x: 120, y: 150)

        let shownCard = try Self.rendered(picture: picture, layout: layout, named: "walk-share-shown")
        let hiddenCard = try Self.rendered(picture: picture, layout: hidden, named: "walk-share-hidden")
        let shown = try Self.pixel(shownCard, at: spot)
        let gone = try Self.pixel(hiddenCard, at: spot)
        let photo = try Self.pixel(hiddenCard, at: CGPoint(x: 300, y: 320))

        #expect(shown.green < photo.green - 25)
        #expect(abs(gone.green - photo.green) < 8)
    }

    @Test("a card with no picture is drawn on the hike's colour")
    func noPictureIsTheTint() throws {
        var layout = WalkShareLayout.standard
        layout.hidden = [.stats, .route, .elevation]
        let card = try Self.rendered(picture: nil, layout: layout, named: "walk-share-plain")
        let top = try Self.pixel(card, at: CGPoint(x: 180, y: 20))
        let bottom = try Self.pixel(card, at: CGPoint(x: 40, y: 560))

        #expect(top.green > top.red + 30 && top.green > top.blue + 30, "green, for a green hike: \(top)")
        #expect(bottom.green < top.green, "and darker towards the figures")
    }

    /// The rest of the card is the same picture each time, so only the icon
    /// in the signature can tell two of these apart.
    @Test("the card is signed with the icon the app wears")
    func signedWithTheChosenIcon() throws {
        let cards = try AppIconChoice.allCases.map { icon in
            let data = try #require(WalkShareImage(
                card: WalkShareFixture.card(icon: icon),
                layout: .standard,
                photoFrame: WalkSharePhotoFrame(),
                canvas: Self.canvas
            ).render())
            Attachment.record(data, named: "walk-share-signed-\(icon.rawValue).jpeg")
            return data
        }

        #expect(Set(cards).count == AppIconChoice.allCases.count)
    }

    @Test("a card with no size yet has nothing to draw")
    func noSizeNoImage() {
        let image = WalkShareImage(
            card: WalkShareFixture.card(),
            layout: .standard,
            photoFrame: WalkSharePhotoFrame(),
            canvas: .zero
        )

        #expect(image.render() == nil)
    }
}
