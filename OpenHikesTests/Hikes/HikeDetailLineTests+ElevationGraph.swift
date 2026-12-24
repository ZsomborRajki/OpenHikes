//
//  HikeDetailLineTests+ElevationGraph.swift
//  OpenHikesTests
//
//  What the hosted hike screen draws where its graph goes while the line is
//  still being read. The hike's color is what tells the pictures apart: the
//  graph and the card that says there are no heights are both drawn in it,
//  and the graph's room is drawn in nothing.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

extension HikeDetailLineTests {
    /// Under the section picker, and within the graph's height of it: the
    /// middle of the graph, of its room and of the card alike.
    private static let graphArea = CGRect(x: areaInset, y: areaTop, width: areaWidth, height: areaHeight)
    private static let areaInset = 40.0
    private static let areaTop = 190.0
    private static let areaWidth = 310.0
    private static let areaHeight = 130.0
    /// How far red and blue must stand over green, of 255, to be the hike's
    /// magenta or a wash of it.
    private static let contrast = 20

    /// How many pixels of the graph's area `window` draws in the hike's color.
    static func tintedPixels(of window: HostedWindow) throws -> Int {
        window.render()
        let drawn = window.window
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let picture = UIGraphicsImageRenderer(size: graphArea.size, format: format).image { _ in
            drawn.drawHierarchy(
                in: drawn.bounds.offsetBy(dx: -graphArea.minX, dy: -graphArea.minY),
                afterScreenUpdates: true
            )
        }
        let bytes = try Picture(#require(picture.cgImage)).rgba
        return stride(from: 0, to: bytes.count, by: 4).count { pixel in
            min(Int(bytes[pixel]), Int(bytes[pixel + 2])) - Int(bytes[pixel + 1]) > contrast
        }
    }

    @Test("a screen whose line is still being read keeps the graph's room empty, then draws the graph in it")
    func theGraphsRoomIsKeptWhileTheLineIsRead() async throws {
        let hike = Fixture.hike(in: container.mainContext) { hike in
            Self.followOff(hike)
            hike.tintHex = "#FF00FF"
        }
        try await RemoteChangeLog.save(container.mainContext, settling: hike)
        lineFetches.arm()
        // Opened whatever happens, or the read waits for good.
        defer { lineFetches.open() }
        model.selectedHikeDidChange(to: hike)

        let window = try host(hike, withHikesList: false)
        defer { window.dismiss() }
        await window.settle(until: "the read of the line is out") { self.lineFetches.isHolding }
        #expect(try Self.tintedPixels(of: window) == 0, "nothing is known about the heights yet")

        lineFetches.open()
        await window.settle(until: "the screen has built its profile") { self.highlight.coordinate != nil }
        #expect(try Self.tintedPixels(of: window) > 0, "the graph, in the hike's color")
    }
}
