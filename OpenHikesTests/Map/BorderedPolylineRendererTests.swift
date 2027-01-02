//
//  BorderedPolylineRendererTests.swift
//  OpenHikesTests
//
//  The outline round the trail being drawn, a recording's line and the shared
//  hikes' lines, drawn into a bitmap with MapKit's own stroke as the
//  reference — see `DirectionalPolylineRendererTests+Border.swift`, whose
//  canvas and pixel helpers these borrow, for what a bitmap can and cannot
//  show about it.
//

import CoreGraphics
import MapKit
@testable import OpenHikes
import Testing

@Suite("Bordered polyline rendering")
struct BorderedPolylineRendererTests {
    private typealias Canvas = DirectionalPolylineRendererTests.Canvas

    private static let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    private static let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    /// How many tiles are drawn at once while the outline changes.
    private static let concurrentDraws = 64

    private static func renderer(
        on polyline: MKPolyline,
        border: CGColor?,
        dashes: [Double] = [],
        alpha: CGFloat = 1
    ) -> BorderedPolylineRenderer {
        let renderer = BorderedPolylineRenderer(polyline: polyline)
        renderer.lineWidth = 6
        renderer.lineJoin = .round
        renderer.lineCap = .round
        renderer.strokeColor = .red.withAlphaComponent(alpha)
        // swiftlint:disable:next legacy_objc_type
        renderer.lineDashPattern = dashes.isEmpty ? nil : dashes.map { NSNumber(value: $0) }
        renderer.borderColor = border
        return renderer
    }

    /// Across the middle of the canvas, for the reason the directional
    /// suite's own `renderCentered` gives.
    private static func renderCentered(
        _ renderer: BorderedPolylineRenderer,
        of polyline: MKPolyline,
        zoomScale: MKZoomScale = 1
    ) throws -> Canvas {
        let canvas = try Canvas()
        canvas.context.translateBy(x: 0, y: CGFloat(canvas.context.height / 2))
        renderer.draw(polyline.boundingMapRect, zoomScale: zoomScale, in: canvas.context)
        return canvas
    }

    /// The same, over a canvas painted opaque grey first and across a whole
    /// tile of it rather than the line's own bounds: what MapKit hands a
    /// renderer is a tile with the map already in it. See
    /// `DirectionalPolylineRendererTests+Basemap.swift` for why an empty
    /// canvas cannot show what a clear does to the map.
    private static func renderOverBasemap(
        _ renderer: BorderedPolylineRenderer,
        of polyline: MKPolyline
    ) throws -> Canvas {
        let canvas = try Canvas()
        let width = CGFloat(canvas.context.width), height = CGFloat(canvas.context.height)
        canvas.context.setFillColor(basemap)
        canvas.context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        canvas.context.translateBy(x: 0, y: height / 2)
        let tile = polyline.boundingMapRect.insetBy(dx: 0, dy: -Double(height) / 2)
        renderer.draw(tile, zoomScale: 1, in: canvas.context)
        return canvas
    }

    private static let basemap = CGColor(gray: 0.5, alpha: 1)

    /// Below this alpha a pixel is map the draw took away rather than line
    /// laid over it — the directional suite's basemap tests argue the figure.
    private static let seeThrough: UInt8 = 180

    private static func seeThroughPixels(in canvas: Canvas, below alpha: UInt8 = seeThrough) -> Int {
        guard let data = canvas.context.data else { return 0 }
        let count = canvas.context.width * canvas.context.height
        let bytes = data.bindMemory(to: UInt8.self, capacity: count * 4)
        return (0..<count).count { bytes[$0 * 4 + 3] < alpha }
    }

    @Test("an opaque stroke keeps the map fully opaque even along its anti-aliased edge")
    func opaqueBorderedLineKeepsTheEdge() throws {
        let line = DirectionalPolylineRendererTests.line(to: .init(latitude: 47.59, longitude: 12.90))
        let canvas = try Self.renderOverBasemap(Self.renderer(on: line, border: Self.black), of: line)
        #expect(Self.seeThroughPixels(in: canvas, below: .max) == 0)
    }

    /// Rows of column `x` that are no longer the map's grey — read off the
    /// canvas's top row, which no line here reaches, since the grey is
    /// converted into the bitmap's colour space on the way in.
    private static func markedRows(in canvas: Canvas, column x: Int) -> Int {
        let tolerance = 8
        let gray = canvas.pixel(x: x, row: 0)
        return (0..<canvas.context.height).count { row in
            zip(canvas.pixel(x: x, row: row), gray).prefix(3).contains { abs(Int($0) - Int($1)) > tolerance }
        }
    }

    @Test("no border, or a clear one, draws exactly the plain line")
    func noBorderDrawsThePlainLine() throws {
        let polyline = DirectionalPolylineRendererTests.line()
        let plain = try Self.renderCentered(Self.renderer(on: polyline, border: nil), of: polyline)
        let clear = try Self.renderCentered(
            Self.renderer(on: polyline, border: CGColor(red: 0, green: 0, blue: 0, alpha: 0)),
            of: polyline
        )
        #expect(plain.inkedPixels > 0)
        #expect(clear.inkedPixels == plain.inkedPixels)
    }

    /// A 6 pt line carries a 2 pt border each side, so the band grows from 6
    /// rows to 10, a row either way for anti-aliasing.
    @Test("the border reaches past the line by the border's width on each side")
    func borderWidensTheBand() throws {
        let polyline = DirectionalPolylineRendererTests.line()
        let line = try Self.renderCentered(Self.renderer(on: polyline, border: nil), of: polyline)
        let bordered = try Self.renderCentered(Self.renderer(on: polyline, border: Self.black), of: polyline)

        let lineRows = line.inkedRows(inColumn: 100)
        let borderedRows = bordered.inkedRows(inColumn: 100)
        #expect(lineRows > 0)
        #expect((3...5).contains(borderedRows - lineRows), "\(lineRows) rows grew to \(borderedRows)")
    }

    /// The line's own dashes, not a route pattern's: the maker's legs and the
    /// recording dash by what their state means.
    @Test("a dashed line's border follows its own dashes and leaves the gaps open")
    func dashedBorderFollowsTheLinesDashes() throws {
        let polyline = DirectionalPolylineRendererTests.line()
        // Gaps wide enough to survive the round caps a 6 pt line and its
        // 10 pt border put on each dash.
        let dashes = [10.0, 20.0]
        let lineOnly = try Self.renderCentered(
            Self.renderer(on: polyline, border: nil, dashes: dashes),
            of: polyline,
            zoomScale: 0.5
        )
        let bordered = try Self.renderCentered(
            Self.renderer(on: polyline, border: Self.black, dashes: dashes),
            of: polyline,
            zoomScale: 0.5
        )

        let row = try #require(lineOnly.mostInkedRow)
        let width = lineOnly.context.width
        let lineColumns = (0..<width).filter { lineOnly.isInked(x: $0, row: row) }
        let borderedColumns = (0..<width).filter { bordered.isInked(x: $0, row: row) }
        #expect(lineOnly.inkedRuns(inRow: row).count > 1, "precondition: the line is dashed")
        #expect(lineColumns.allSatisfy { bordered.isInked(x: $0, row: row) })
        #expect(borderedColumns.count > lineColumns.count, "the outline reached no further than the dashes")
        #expect(borderedColumns.count < width, "the outline closed the gaps between dashes")
    }

    /// The recording's red is translucent. The border is a ring round it,
    /// so the middle of the line is the line's own colour at its own alpha,
    /// not red over black.
    @Test("a translucent line shows no border through it")
    func translucentLineIsNotDarkened() throws {
        let polyline = DirectionalPolylineRendererTests.line()
        let plain = try Self.renderCentered(Self.renderer(on: polyline, border: nil, alpha: 0.5), of: polyline)
        let bordered = try Self.renderCentered(
            Self.renderer(on: polyline, border: Self.black, alpha: 0.5),
            of: polyline
        )
        let row = try #require(plain.mostInkedRow)
        #expect(bordered.pixel(x: 100, row: row) == plain.pixel(x: 100, row: row))
    }

    /// The shared hikes' lines are faded, and outlined faded too. The ring
    /// is cut by clearing the line's stroke out of the copy under it. Drawn
    /// straight into the tile, that clear took the map out from under the
    /// line as well, and the faded line was laid over nothing.
    @Test("a translucent bordered line leaves the map under it")
    func translucentBorderedLineKeepsTheMap() throws {
        let polyline = DirectionalPolylineRendererTests.line()
        let faded = CGFloat(0.5)
        let plain = try Self.renderOverBasemap(Self.renderer(on: polyline, border: nil, alpha: faded), of: polyline)
        let bordered = try Self.renderOverBasemap(
            Self.renderer(on: polyline, border: Self.black.copy(alpha: faded), alpha: faded),
            of: polyline
        )
        let reference = try Self.renderCentered(Self.renderer(on: polyline, border: nil), of: polyline)
        let row = try #require(reference.mostInkedRow)

        #expect(Self.seeThroughPixels(in: bordered) == 0, "the ring was cleared through the map")
        // The middle is the line over the map, as with no border at all —
        // to within the rounding of compositing it through a layer. Over
        // nothing it would have no grey in it at all.
        let middle = bordered.pixel(x: 100, row: row)
        let expected = plain.pixel(x: 100, row: row)
        #expect(zip(middle, expected).allSatisfy { abs(Int($0) - Int($1)) <= 2 }, "\(middle) is not \(expected)")
    }

    /// The layer that keeps the map is a bitmap only as big as the line, so a
    /// layer cut too small would clip the ring it is there to keep.
    @Test("a translucent line's layer holds the whole of its border")
    func translucentBorderIsWhole() throws {
        let polyline = DirectionalPolylineRendererTests.line()
        let faded = CGFloat(0.5)
        let plain = try Self.renderOverBasemap(Self.renderer(on: polyline, border: nil, alpha: faded), of: polyline)
        let bordered = try Self.renderOverBasemap(
            Self.renderer(on: polyline, border: Self.black.copy(alpha: faded), alpha: faded),
            of: polyline
        )
        let lineRows = Self.markedRows(in: plain, column: 100)
        let borderedRows = Self.markedRows(in: bordered, column: 100)
        #expect(lineRows > 0)
        #expect((3...5).contains(borderedRows - lineRows), "\(lineRows) rows grew to \(borderedRows)")
    }

    /// The layer is a bitmap made on every draw, so it is never larger than the
    /// tile.
    @Test("a layer is the line and its stroke, cut at the tile's edge, and none where they miss the tile")
    func layerStopsAtTheTile() {
        let renderer = Self.renderer(on: DirectionalPolylineRendererTests.line(), border: nil)
        let line = MKMapRect(x: 1000, y: 2000, width: 100, height: 0)
        func layer(in tile: MKMapRect) -> CGRect? { renderer.layerRect(over: line, reach: 10, in: tile) }

        let whole = MKMapRect(x: 900, y: 1900, width: 256, height: 256)
        #expect(layer(in: whole) == renderer.rect(for: MKMapRect(x: 990, y: 1990, width: 120, height: 20)))
        let crossed = MKMapRect(x: 1050, y: 1995, width: 256, height: 256)
        #expect(layer(in: crossed) == renderer.rect(for: MKMapRect(x: 1050, y: 1995, width: 60, height: 15)))
        #expect(layer(in: MKMapRect(x: 1110, y: 1900, width: 256, height: 256)) == nil, "they only touch")
        #expect(layer(in: MKMapRect(x: 1500, y: 1900, width: 256, height: 256)) == nil)
    }

    // MARK: - An outline that changes

    /// The map turning over changes the outline of a line MapKit has already
    /// drawn (`MapCoordinator+LineOutlines.swift`), and the copy of the line
    /// the outline is drawn from is kept between draws.
    @Test("a new outline colour reaches a line already drawn")
    func aNewOutlineReachesALineAlreadyDrawn() throws {
        let polyline = DirectionalPolylineRendererTests.line()
        let renderer = Self.renderer(on: polyline, border: Self.black)
        let plain = try Self.renderCentered(Self.renderer(on: polyline, border: nil), of: polyline)
        let before = try Self.renderCentered(renderer, of: polyline).ring(around: plain)
        #expect(!before.isEmpty && before.allSatisfy(Canvas.isBlack), "precondition: \(before)")

        renderer.borderColor = Self.white
        let after = try Self.renderCentered(renderer, of: polyline).ring(around: plain)
        #expect(!after.isEmpty && after.allSatisfy(Canvas.isWhite), "\(after)")
    }

    /// The outline changes on the main thread while MapKit draws the line on
    /// its tile threads. A draw that read the old colour must not leave its
    /// copy of the line behind for the draws after the change, which would
    /// keep the old outline on screen. Under the Thread Sanitizer this is
    /// also where a colour read while it is written shows.
    @Test("an outline changed while the line is drawn on other threads ends in its new colour")
    func anOutlineChangedMidDrawEndsInItsNewColor() async throws {
        let polyline = DirectionalPolylineRendererTests.line()
        let tiles = TileThreads(renderer: Self.renderer(on: polyline, border: Self.black, alpha: 0.5), of: polyline)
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

        let plain = try Self.renderCentered(Self.renderer(on: polyline, border: nil, alpha: 0.5), of: polyline)
        let ring = try Self.renderCentered(tiles.renderer, of: polyline).ring(around: plain)
        #expect(!ring.isEmpty && ring.allSatisfy(Canvas.isWhite), "after \(turns) turns: \(ring)")
    }
}
