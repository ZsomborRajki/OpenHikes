//
//  DirectionalPolylineRendererTests+Restyle.swift
//  OpenHikesTests
//
//  The renderer draws from copies of the line that an earlier draw prepared.
//  So a line changed after it was drawn has to come out as one that had the
//  change from the start.
//

import CoreGraphics
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing
import UIKit

// swiftlint:disable no_magic_numbers

extension DirectionalPolylineRendererTests {
    /// Every way the line's stroke can change.
    enum StrokeChange: CaseIterable {
        case border, cap, color, dashes, dashPhase, join, pattern, width

        func apply(to renderer: DirectionalPolylineRenderer) {
            switch self {
            case .border: renderer.borderColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
            case .cap: renderer.lineCap = .round
            case .color: renderer.strokeColor = .blue.withAlphaComponent(0.5)
            case .dashes: renderer.lineDashPattern = [12, 12]
            case .dashPhase: renderer.lineDashPhase = 10
            case .join: renderer.lineJoin = .bevel
            case .pattern: renderer.pattern = .directional
            case .width: renderer.lineWidth = 12
            }
        }
    }

    /// A dashed, outlined, translucent line with two bends and its first leg
    /// colored, whole or paused between the bends: between the two, every copy
    /// the renderer keeps is drawn from.
    private static func bentLine(paused: Bool) -> (renderer: DirectionalPolylineRenderer, line: MKPolyline) {
        let start = line().points()[0]
        let points = [(0, 0), (50, 80), (100, 0), (130, 0), (180, 80), (230, 0)].map { east, south in
            MKMapPoint(x: start.x + east, y: start.y + south)
        }
        func polyline(_ range: ClosedRange<Int>) -> MKPolyline {
            MKPolyline(points: Array(points[range]), count: range.count)
        }
        let whole = polyline(0...5)
        let renderer = DirectionalPolylineRenderer(polyline: whole)
        renderer.pattern = .dashed
        renderer.lineWidth = 8
        renderer.lineCap = .butt
        renderer.lineDashPattern = [24, 20]
        renderer.strokeColor = .red.withAlphaComponent(0.5)
        renderer.borderColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        renderer.setShades([
            .init(polyline: polyline(0...1), color: CGColor(red: 1, green: 1, blue: 0, alpha: 0.5)),
        ])
        if paused { renderer.setRuns([polyline(0...2), polyline(3...5)], pausedLegs: [2]) }
        return (renderer, whole)
    }

    private static func picture(of drawn: (renderer: DirectionalPolylineRenderer, line: MKPolyline)) throws -> Data {
        let canvas = try Canvas()
        canvas.context.translateBy(x: 12, y: 80)
        // Past the line's own bounds, which cut the outside of its bends off.
        let tile = drawn.line.boundingMapRect.insetBy(dx: -20, dy: -20)
        drawn.renderer.draw(tile, zoomScale: 1, in: canvas.context)
        let data = try #require(canvas.context.data)
        return Data(bytes: data, count: canvas.context.bytesPerRow * canvas.context.height)
    }

    @Test(
        "a line changed after it was drawn looks like one that had the change from the start",
        arguments: StrokeChange.allCases, [false, true]
    )
    func aChangeReachesEveryCopy(change: StrokeChange, paused: Bool) throws {
        let fresh = Self.bentLine(paused: paused)
        change.apply(to: fresh.renderer)
        let expected = try Self.picture(of: fresh)

        let changed = Self.bentLine(paused: paused)
        #expect(try Self.picture(of: changed) != expected, "precondition: the change shows")
        change.apply(to: changed.renderer)
        #expect(try Self.picture(of: changed) == expected)
    }

    /// Nothing else says that a property added to the renderer has to make it
    /// forget its copies. One that changes the stroke goes in ``StrokeChange``
    /// as well as here.
    @Test("every property the renderer stores is one the test above changes, or holds the line's parts")
    func everyStoredPropertyIsAccountedFor() {
        let renderer = Self.renderer(.solid, on: Self.line())
        let stored = Set(Mirror(reflecting: renderer).children.compactMap(\.label))
        #expect(stored == ["heldBorderColor", "pattern", "borderLine", "runState", "shadeState"])
    }
}

// swiftlint:enable no_magic_numbers
