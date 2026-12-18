//
//  TrailWidgetRecordingTraceTests.swift
//  OpenWidgetTests
//
//  A recording's trace as it is drawn under the widget's clock. The trace
//  is in the widget's background, which reaches its edges, and the clock in
//  its content, which the system holds in by a margin a hosted render does
//  not have. So the trace is drawn here for the margin a Home Screen gives,
//  and its pixels are read: on a Home Screen it ran under the clock.
//

import CoreGraphics
import Foundation
import OpenHikesShared
import SwiftUI
import Testing
import WidgetKit

// swiftlint:disable no_magic_numbers

@Suite("Trail widget recording trace")
@MainActor
struct TrailWidgetRecordingTraceTests {
    private typealias Content = TrailWidgetEntryView.RecordingWidgetContent
    private typealias Coordinate = SharedTrailSnapshot.CodableCoordinate

    /// The system's margin round a Home Screen widget's content.
    private static let margin: Double = 16
    private static let scale: CGFloat = 2

    private static let sizes: [(family: WidgetFamily, size: CGSize)] = [
        (.systemSmall, CGSize(width: 148, height: 148)),
        (.systemSmall, CGSize(width: 170, height: 170)),
        (.systemMedium, CGSize(width: 321, height: 148)),
        (.systemMedium, CGSize(width: 364, height: 170)),
        (.systemLarge, CGSize(width: 338, height: 354)),
    ]

    /// Traces that fill the height they are given: straight up, straight
    /// down, and slantwise.
    private static let traces: [[Coordinate]] = [
        [.init(latitude: 47.56, longitude: 13), .init(latitude: 47.60, longitude: 13)],
        [.init(latitude: 47.60, longitude: 13), .init(latitude: 47.56, longitude: 13)],
        [.init(latitude: 47.56, longitude: 13), .init(latitude: 47.60, longitude: 13.004)],
    ]

    private static func recording(_ trace: [Coordinate]) -> SharedRecordingSnapshot {
        SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: Date(timeIntervalSince1970: 1_800_000_000),
            distanceMeters: 2160,
            pointCount: 300,
            polyline: trace,
            elapsedSeconds: 1740,
            updatedAt: Date(timeIntervalSince1970: 1_800_001_800)
        )
    }

    /// How tall the clock's line is drawn.
    private static func clockLineHeight() throws -> Double {
        let clock = TrailWidgetFooter(recording: recording(traces[0]), shown: 3)
        let line = TrailWidgetFooterLine(footer: clock, onMap: false).frame(width: 124)
        return try #require(ImageRenderer(content: line).uiImage).size.height
    }

    /// How far down from its top `view` first draws anything, and how far
    /// up from its bottom it last does, in points.
    private static func drawnInsets(of view: some View) throws -> (top: Double, bottom: Double) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        let image = try #require(renderer.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(
            pixels.withUnsafeMutableBytes { buffer in
                CGContext(
                    data: buffer.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            }
        )
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Rows from the top, as the bitmap holds them.
        let drawn = (0..<height).filter { row in
            (0..<width).contains { pixels[(row * width + $0) * 4 + 3] > 8 }
        }
        let first = try #require(drawn.first), last = try #require(drawn.last)
        return (Double(first) / scale, Double(height - 1 - last) / scale)
    }

    @Test("on a Home Screen a recording's trace stops above its clock's line, in every size")
    func traceIsClearOfTheClock() throws {
        let lineHeight = try Self.clockLineHeight()
        #expect(lineHeight > 10)
        for (family, size) in Self.sizes {
            let layout = TrailWidgetLayout(family: family)
            // Where the clock's line stands, up from the widget's edge.
            let clockTop = Self.margin + layout.padding + lineHeight
            for trace in Self.traces {
                let view = Content.trace(of: Self.recording(trace), layout: layout, margin: Self.margin)
                    .frame(width: size.width, height: size.height)
                let insets = try Self.drawnInsets(of: view)
                #expect(insets.bottom >= clockTop, "\(size), \(trace)")
                // And within a few points of what the line is given: the
                // trace has the room there is.
                let reach = Content.clockLineReach(padding: layout.padding, margin: Self.margin)
                #expect(insets.bottom <= reach + 4, "\(size), \(trace)")
                // In the middle, to within what its two ends' marks differ by.
                #expect(abs(insets.top - insets.bottom) <= 3, "\(size), \(trace)")
            }
        }
    }

    /// The hosted render's margin, and a widget with none: the trace keeps
    /// the room of a widget with no margin under it.
    @Test("with no margin under the content the trace takes less off itself")
    func noMarginTakesLess() {
        let layout = TrailWidgetLayout(family: .systemSmall)
        let home = Content.tracePadding(layout: layout, margin: 16)
        let none = Content.tracePadding(layout: layout, margin: 0)
        #expect(home - none == 16)
        #expect(none >= 0)
    }
}

// swiftlint:enable no_magic_numbers
