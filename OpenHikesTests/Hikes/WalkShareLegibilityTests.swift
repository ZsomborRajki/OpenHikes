//
//  WalkShareLegibilityTests.swift
//  OpenHikesTests
//
//  The white figures can be read on any picture: over white, the scrim under
//  bare figures and the tint over their frost both bring the ground behind
//  the name down to ``WalkShareMetrics/legibleGround``, and a darker picture
//  keeps the frost's light tint. Measured on the exported picture, beside
//  the name, which is where a ramp through the box once left it lightest.
//

import CoreGraphics
@testable import OpenHikes
import RealModule
import SwiftUI
import Testing
import UIKit

// swiftlint:disable no_magic_numbers

@Suite("Walk share legibility")
struct WalkShareLegibilityTests {
    private static let canvas = CGSize(width: 360, height: 640)
    /// The darkest the ground under the name may be read as, in a JPEG
    /// channel: ``WalkShareMetrics/legibleGround`` and a little for the
    /// compression.
    private static let legibleChannel = Int((WalkShareMetrics.legibleGround * 255).rounded(.up)) + 4

    /// The card with the figures alone, in `style`, drawn on `photo`, and
    /// the green of the ground just left of the name.
    private static func groundBesideTheName(
        on photo: PhotoImage,
        style: WalkShareBoxStyle,
        named name: String
    ) async throws -> Int {
        var layout = WalkShareLayout.standard
        layout.hidden = [.route, .elevation]
        layout.statsStyle = style
        let card = WalkShareFixture.card()
        let box = Self.statsFrame(card: card, layout: layout)
        let data = try #require(WalkShareImage(
            card: card,
            picture: await WalkSharePicture.make(from: photo),
            layout: layout,
            photoFrame: WalkSharePhotoFrame(),
            canvas: canvas
        ).render())
        Attachment.record(data, named: "\(name).jpeg")
        let image = try #require(UIImage(data: data)?.cgImage)
        let scale = CGFloat(image.width) / canvas.width
        // Inside the box's padding, left of the name's first letter, on the
        // name's line: the top line of the box, clear of a card's corner.
        let spot = CGPoint(x: box.minX + 3, y: box.minY + 20)
        let pixel = try #require(WalkShareFixture.pixel(in: image, at: CGPoint(x: spot.x * scale, y: spot.y * scale)))
        return pixel.green
    }

    /// Where the export draws the figures, measured as it measures them.
    @MainActor
    private static func statsFrame(card: WalkShareCard, layout: WalkShareLayout) -> CGRect {
        let content = WalkShareBoxContent(
            widget: .stats,
            card: card,
            layout: layout,
            metric: WalkShareMetrics.unit(for: canvas) * layout[.stats].scale,
            canvas: canvas
        )
        let size = UIHostingController(rootView: content)
            .sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity))
        let center = WalkShareLayout.drawnCenter(of: layout[.stats].center, boxSize: size, canvas: canvas)
        return CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    @Test("over white, the ground beside the name is dark enough for white text", arguments: WalkShareBoxStyle.allCases)
    func whiteIsDarkenedBehindTheName(style: WalkShareBoxStyle) async throws {
        let white = WalkShareFixture.photo(.white, size: Self.canvas)

        let ground = try await Self.groundBesideTheName(on: white, style: style, named: "walk-share-white-\(style)")

        #expect(ground <= Self.legibleChannel, "\(ground) of 255 behind white figures")
    }

    @Test("over a dark picture, the figures' frost keeps its light tint")
    func darkKeepsTheLightTint() async throws {
        var white: CGFloat = 0
        UIColor.darkGray.getWhite(&white, alpha: nil)
        let ground = try await Self.groundBesideTheName(
            on: WalkShareFixture.photo(.darkGray, size: Self.canvas),
            style: .card,
            named: "walk-share-dark-card"
        )
        let expected = white * (1 - WalkShareMetrics.backingOpacity) * 255

        #expect(
            CGFloat(ground).isApproximatelyEqual(to: expected, absoluteTolerance: 6),
            "\(ground) of 255, tinted \(expected)"
        )
    }

    @Test("the tint is as dark as white text needs over the ground, and never lighter than the frost's own")
    func tintFollowsTheGround() {
        let light = WalkShareMetrics.backingOpacity
        let legible = WalkShareMetrics.legibleGround

        #expect(WalkShareMetrics.backingOpacity(over: 0) == light)
        #expect(WalkShareMetrics.backingOpacity(over: legible / (1 - light)) == light, "already dark enough")
        #expect(WalkShareMetrics.backingOpacity(over: .nan) == light)
        for brightness in [0.6, 0.8, 1.0] as [CGFloat] {
            let tinted = brightness * (1 - WalkShareMetrics.backingOpacity(over: brightness))
            #expect(tinted.isApproximatelyEqual(to: legible, absoluteTolerance: 1e-9), "over \(brightness)")
        }
    }

    @Test("the ground is read where a box is, and only there")
    func groundIsReadUnderTheBox() throws {
        let split = WalkShareFixture.splitPhoto(left: .black, right: .white, size: CGSize(width: 40, height: 20))
        let ground = try #require(WalkShareGround(split))

        #expect(ground.columns == 40 && ground.rows == 20)
        #expect(ground.brightest(in: CGRect(x: 0, y: 0, width: 0.45, height: 1)) < 0.01, "the black half")
        #expect(ground.brightest(in: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)) > 0.99, "reaching the white")
        #expect(ground.brightest(in: CGRect(x: 2, y: 0, width: 1, height: 1)) == 0, "off the picture")
        #expect(ground.brightest(in: CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1)) == 0)
    }

    @Test("the ground's rows are read from the top")
    func groundIsReadTopDown() throws {
        let size = CGSize(width: 20, height: 40)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let whiteOverBlack = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height / 2))
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2))
        }
        let ground = try #require(WalkShareGround(whiteOverBlack))

        #expect(ground.brightest(in: CGRect(x: 0, y: 0, width: 1, height: 0.45)) > 0.99, "white along the top")
        #expect(ground.brightest(in: CGRect(x: 0, y: 0.55, width: 1, height: 0.45)) < 0.01, "black along the bottom")
    }

    @Test("a box's place on the card is found on the picture however it is framed")
    func framingMapsTheBoxOntoThePicture() {
        let image = CGSize(width: 400, height: 400)
        let card = CGSize(width: 200, height: 400)
        // The square photograph fills the tall card at 400 points, so a
        // quarter of it is cut off on each side, and moving it a quarter of
        // the card right shows its left edge.
        var frame = WalkSharePhotoFrame()
        #expect(frame.share(of: CGRect(x: 0, y: 0, width: 200, height: 400), image: image, canvas: card)
            == CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
        frame.offset = CGVector(dx: 0.25, dy: 0)
        #expect(frame.share(of: CGRect(x: 0, y: 0, width: 100, height: 100), image: image, canvas: card)
            == CGRect(x: 0.125, y: 0, width: 0.25, height: 0.25))
    }
}

// swiftlint:enable no_magic_numbers
