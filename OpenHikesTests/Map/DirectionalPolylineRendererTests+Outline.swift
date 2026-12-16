//
//  DirectionalPolylineRendererTests+Outline.swift
//  OpenHikesTests
//
//  The selected hike's outline while the map decides it: the map turning over
//  changes it on a line MapKit has already drawn, and may be drawing (see
//  `MapCoordinator+LineOutlines.swift`). The renderer keeps three copies of
//  the line in the outline's colour, one round the whole line, one round each
//  coloured stretch and one round each walked run, so each way a hike's line
//  can be drawn is asked whether the new colour reached it.
//

import CoreGraphics
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing

extension DirectionalPolylineRendererTests.Canvas {
    /// The pixels of the ring round the line down column `x`: inked here
    /// where `plain`, the same line with no outline, is not.
    func ring(around plain: Self, column x: Int = 100) -> [[UInt8]] {
        (0..<context.height)
            .filter { isInked(x: x, row: $0) && !plain.isInked(x: x, row: $0) }
            .map { pixel(x: x, row: $0) }
    }

    /// White at whatever strength the pixel has: the bitmap is
    /// premultiplied, so a white pixel's colour is its alpha.
    static func isWhite(_ pixel: [UInt8]) -> Bool {
        pixel.prefix(3).allSatisfy { Int($0) >= Int(pixel[3]) - 4 }
    }

    static func isBlack(_ pixel: [UInt8]) -> Bool {
        pixel.prefix(3).allSatisfy { $0 <= 4 }
    }
}

extension DirectionalPolylineRendererTests {
    /// The ways a hike's line is drawn, by which copies of it are outlined.
    enum OutlinedLine: CaseIterable {
        /// In the hike's own colour, whole.
        case plain
        /// Coloured from end to end, as *Color By* draws one by elevation.
        case colored
        /// Paused, and so stroked run by run.
        case cut
    }

    private static let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    private static let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    /// How many tiles are drawn at once while the outline changes.
    private static let concurrentDraws = 64
    /// Where the cut line's points fall, in map points from its start. Its
    /// middle leg is the paused one, and the ring is read off the first.
    private static let outlinedColumns: [Double] = [0, 150, 200, 250] // swiftlint:disable:this no_magic_numbers

    private static func polyline(_ coordinates: some Collection<CLLocationCoordinate2D>) -> MKPolyline {
        MKPolyline(coordinates: Array(coordinates), count: coordinates.count)
    }

    /// A renderer of `kind`, translucent so that it draws through every layer
    /// it has, and its line.
    private static func outlined(
        _ kind: OutlinedLine,
        border: CGColor?
    ) -> (renderer: DirectionalPolylineRenderer, polyline: MKPolyline) {
        let start = line().points()[0]
        let coordinates = outlinedColumns.map { MKMapPoint(x: start.x + $0, y: start.y).coordinate }
        let whole = polyline(coordinates)
        let renderer = renderer(.solid, on: whole)
        renderer.strokeColor = .red.withAlphaComponent(0.5)
        renderer.borderColor = border
        switch kind {
        case .plain: break
        case .colored:
            renderer.setShades([
                .init(polyline: polyline(coordinates), color: CGColor(red: 1, green: 1, blue: 0, alpha: 0.5)),
            ])
        case .cut:
            renderer.setRuns([polyline(coordinates[0...1]), polyline(coordinates[2...3])], pausedLegs: [1])
        }
        return (renderer, whole)
    }

    /// Across the middle of the canvas, for the reason the border's tests
    /// draw theirs there.
    private static func drawn(_ renderer: DirectionalPolylineRenderer, of polyline: MKPolyline) throws -> Canvas {
        let canvas = try Canvas()
        canvas.context.translateBy(x: 0, y: CGFloat(canvas.context.height / 2))
        renderer.draw(polyline.boundingMapRect, zoomScale: 1, in: canvas.context)
        return canvas
    }

    @Test("a new outline colour reaches a line already drawn", arguments: OutlinedLine.allCases)
    func aNewOutlineReachesALineAlreadyDrawn(kind: OutlinedLine) throws {
        let bare = Self.outlined(kind, border: nil)
        let plain = try Self.drawn(bare.renderer, of: bare.polyline)
        let (renderer, polyline) = Self.outlined(kind, border: Self.black)
        let before = try Self.drawn(renderer, of: polyline).ring(around: plain)
        #expect(!before.isEmpty && before.allSatisfy(Canvas.isBlack), "precondition: \(before)")

        renderer.borderColor = Self.white
        let after = try Self.drawn(renderer, of: polyline).ring(around: plain)
        #expect(!after.isEmpty && after.allSatisfy(Canvas.isWhite), "\(after)")
    }

    /// The outline changes on the main thread while MapKit draws the line on
    /// its tile threads. A draw that read the old colour must not leave a
    /// copy of the line behind for the draws after the change. Under the
    /// Thread Sanitizer this is also where a colour read while it is written
    /// shows.
    @Test(
        "an outline changed while the line is drawn on other threads ends in its new colour",
        arguments: OutlinedLine.allCases
    )
    func anOutlineChangedMidDrawEndsInItsNewColor(kind: OutlinedLine) async throws {
        let (renderer, polyline) = Self.outlined(kind, border: Self.black)
        let tiles = TileThreads(renderer: renderer, of: polyline)
        let count = Self.concurrentDraws
        let drawing = Task.detached { tiles.draw(count) }
        // Turned over and back while those draws run, and white for the
        // half of them still to come.
        var turns = 0
        while tiles.drawn < count / 2 {
            tiles.renderer.borderColor = turns.isMultiple(of: 2) ? Self.white : Self.black
            turns += 1
            await Task.yield()
        }
        tiles.renderer.borderColor = Self.white
        await drawing.value

        let bare = Self.outlined(kind, border: nil)
        let plain = try Self.drawn(bare.renderer, of: bare.polyline)
        let ring = try Self.drawn(tiles.renderer, of: polyline).ring(around: plain)
        #expect(!ring.isEmpty && ring.allSatisfy(Canvas.isWhite), "after \(turns) turns: \(ring)")
    }
}
