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

    /// The alpha of every pixel `view` draws, row by row from the top. `view`
    /// has to draw something: the system waits two seconds for a `Canvas`, and
    /// on a busy machine hands back an empty picture, so one is drawn again.
    private static func alphas(of view: some View) throws -> [[UInt8]] {
        var rows = try renderedAlphas(of: view)
        for _ in 1...3 where isEmpty(rows) {
            rows = try renderedAlphas(of: view)
        }
        let timedOut = isEmpty(rows)
        try #require(!timedOut, "the render timed out")
        return rows
    }

    private static func isEmpty(_ rows: [[UInt8]]) -> Bool {
        rows.allSatisfy { row in row.allSatisfy { $0 == 0 } }
    }

    private static func renderedAlphas(of view: some View) throws -> [[UInt8]] {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        let image = try #require(renderer.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        // The context draws through the pointer, which is good only in here.
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return (0..<height).map { row in (0..<width).map { pixels[(row * width + $0) * 4 + 3] } }
    }

    /// How far down from its top `view` first draws anything, and how far
    /// up from its bottom it last does, in points.
    private static func drawnInsets(of view: some View) throws -> (top: Double, bottom: Double) {
        let rows = try alphas(of: view)
        let drawn = rows.indices.filter { row in rows[row].contains { $0 > 8 } }
        let first = try #require(drawn.first), last = try #require(drawn.last)
        return (Double(first) / scale, Double(rows.count - 1 - last) / scale)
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

    /// Straight up in three legs, the middle one a drive: with it named as a
    /// pause, the solid line is gone from the middle of the widget and stays
    /// at either end.
    @Test("a recording's trace is not drawn as trail where it was paused")
    func traceBreaksAtAPause() throws {
        let size = CGSize(width: 170, height: 170)
        var paused = Self.recording([47.56, 47.57, 47.59, 47.60].map { .init(latitude: $0, longitude: 13) })
        func solidRows() throws -> Set<Int> {
            let view = Content.trace(of: paused, layout: TrailWidgetLayout(family: .systemSmall), margin: Self.margin)
                .frame(width: size.width, height: size.height)
            let rows = try Self.alphas(of: view)
            return Set(rows.indices.filter { row in rows[row].contains { $0 > 250 } })
        }
        let whole = try solidRows()
        paused.pauseIndices = [2]
        let broken = try solidRows()

        let middle = Set((whole.count / 2 - 10 + (whole.min() ?? 0))..<(whole.count / 2 + 10 + (whole.min() ?? 0)))
        #expect(whole.isSuperset(of: middle))
        #expect(broken.isDisjoint(with: middle))
        #expect(broken.min() == whole.min())
        #expect(broken.max() == whole.max())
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
