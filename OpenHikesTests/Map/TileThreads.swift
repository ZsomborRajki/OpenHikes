//
//  TileThreads.swift
//  OpenHikesTests
//
//  Draws a line on several threads at once, as MapKit draws one on its tile
//  threads, for the suites that change its outline while it is drawn.
//

import CoreGraphics
import Dispatch
import MapKit
import os

/// A renderer and its line, carried to the threads the test draws on as
/// MapKit carries its own to its tile threads: neither type says it is
/// `Sendable`, and how the renderer holds up there is what is tested.
nonisolated final class TileThreads<Renderer: MKPolylineRenderer>: @unchecked Sendable {
    let renderer: Renderer
    let polyline: MKPolyline
    private let finished = OSAllocatedUnfairLock(initialState: 0)

    init(renderer: Renderer, of polyline: MKPolyline) {
        self.renderer = renderer
        self.polyline = polyline
    }

    /// How many draws have finished.
    var drawn: Int { finished.withLock { $0 } }

    /// Draws the line `count` times, as many at once as the machine
    /// allows, each into a tile of its own.
    func draw(_ count: Int) {
        let side = 256
        DispatchQueue.concurrentPerform(iterations: count) { _ in
            guard let context = CGContext(
                data: nil,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.translateBy(x: 0, y: CGFloat(side / 2))
            renderer.draw(polyline.boundingMapRect, zoomScale: 1, in: context)
            finished.withLock { $0 += 1 }
        }
    }
}
