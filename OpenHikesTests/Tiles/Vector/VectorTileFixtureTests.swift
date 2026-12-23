//
//  VectorTileFixtureTests.swift
//  OpenHikesTests
//
//  A picture the vector suites cannot read fails the test that reads it:
//  taken for a black one, it would pass every check of a color it lacks.
//

import CoreGraphics
import CoreImage
import Foundation
@testable import OpenHikes
import Testing
import UIKit

@Suite("Reading a drawn vector tile")
struct VectorTileFixtureTests {
    private let tile = VectorTileAddress(z: 14, x: 8800, y: 5700)

    @Test("a picture that cannot be read fails the test, and gives no pixels")
    func unreadablePictureFails() throws {
        let image = try #require(
            try VectorTileFixture.image([VectorTileFixture.land], from: tile, drawing: tile)
        )
        var gavePixels = false

        // Four bytes of premultiplied RGBA are no format a CMYK canvas has.
        withKnownIssue {
            _ = try VectorTileFixture.rgba(of: image, in: CGColorSpace.genericCMYK)
            gavePixels = true
        }

        #expect(!gavePixels)
    }

    @Test("a tile with no bitmap behind it fails the test, and no tile at all has no color")
    func tileWithNoBitmap() throws {
        let blank = TileImage(ciImage: CIImage(color: .red))
        var gaveAnswer = false

        withKnownIssue {
            _ = try VectorTileFixture.image(blank, has: "#FF0000")
            gaveAnswer = true
        }

        #expect(!gaveAnswer)
        #expect(try !VectorTileFixture.image(nil as TileImage?, has: "#FF0000"))
    }
}
