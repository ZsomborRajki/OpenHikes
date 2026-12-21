//
//  WalkShareTestSupport.swift
//  OpenHikesTests
//
//  What the share card's suites build their cards from: a card with known
//  figures, a picture of one flat colour or two, and an editor on defaults of
//  the suite's own.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import SwiftUI
import Synchronization
import Testing
import UIKit

// swiftlint:disable no_magic_numbers

nonisolated enum WalkShareFixture {
    /// The card the layout rules' arithmetic is written for: twice as tall
    /// as wide, with an 18 point margin and a wordmark band 64 points deep.
    static let canvas = CGSize(width: 400, height: 800)
    static let margin: CGFloat = 18
    /// A box small enough to move freely on ``canvas``.
    static let box = CGSize(width: 100, height: 60)

    static func figures(title: String = "Ridge Loop") -> WalkShareFigures {
        WalkShareFigures(
            title: title,
            coveredMeters: 5000,
            walkedMeters: 5000,
            activeSeconds: 3600,
            ascentMeters: 420,
            descentMeters: 400,
            completion: 1,
            startedAt: Date(timeIntervalSince1970: 1_750_000_000)
        )
    }

    /// A card whose route is one diagonal and whose profile is one climb.
    static func card(
        title: String = "Ridge Loop",
        elevation: WalkShareElevationShape = WalkShareElevationShape(
            profile: [[CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 0)]],
            walked: []
        )
    ) -> WalkShareCard {
        WalkShareCard(
            figures: figures(title: title),
            shape: WalkShareRouteShape(trail: [[.zero, CGPoint(x: 1, y: 1)]], walked: []),
            elevation: elevation,
            tint: .green
        )
    }

    /// A picture of one colour.
    static func photo(_ color: UIColor = .systemTeal, size: CGSize = CGSize(width: 400, height: 300)) -> PhotoImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// A picture whose left half is one colour and whose right half another.
    static func splitPhoto(left: UIColor, right: UIColor, size: CGSize) -> PhotoImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            left.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
            right.setFill()
            context.fill(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
        }
    }

    /// An editor on ``canvas``, with nothing remembered.
    @MainActor
    static func model(
        suite: String,
        card: WalkShareCard = card(),
        mapRenderer: WalkShareMapRendering? = nil
    ) throws -> (model: WalkShareEditorModel, defaults: UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let model = WalkShareEditorModel(card: card, defaults: defaults, mapRenderer: mapRenderer)
        model.setCanvasSize(canvas)
        return (model, defaults)
    }

    /// The red, green and blue of the pixel at `point`, counted from the top
    /// left of `image`.
    static func pixel(in image: CGImage, at point: CGPoint) -> (red: Int, green: Int, blue: Int)? {
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn = pixel.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            // Core Graphics counts up from the bottom.
            context.draw(
                image,
                in: CGRect(
                    x: -point.x.rounded(),
                    y: -(CGFloat(image.height) - 1 - point.y.rounded()),
                    width: CGFloat(image.width),
                    height: CGFloat(image.height)
                )
            )
            return true
        }
        return drawn ? (Int(pixel[0]), Int(pixel[1]), Int(pixel[2])) : nil
    }
}

/// The shapes a stub map renderer was asked for, in order.
nonisolated final class WalkShareMapAsks: Sendable {
    private let formats = Mutex<[WalkShareFormat]>([])

    var all: [WalkShareFormat] { formats.withLock { $0 } }

    /// A renderer that notes each request and answers a plain picture of the
    /// size a map of that shape is.
    var renderer: WalkShareMapRendering {
        { request in
            self.formats.withLock { $0.append(request.format) }
            return WalkShareFixture.photo(size: WalkShareMap.pointSize(for: request.format))
        }
    }
}

/// A stub map renderer that answers every request at once but the second,
/// which it holds until ``release()``: a map still being drawn when the
/// hiker makes another choice.
nonisolated final class WalkShareHeldMap: Sendable {
    private let formats = Mutex<[WalkShareFormat]>([])
    private let held = Mutex<CheckedContinuation<Void, Never>?>(nil)

    var all: [WalkShareFormat] { formats.withLock { $0 } }
    /// Whether the second request is waiting to be answered.
    var isHolding: Bool { held.withLock { $0 != nil } }

    var renderer: WalkShareMapRendering {
        { request in
            let count = self.formats.withLock { asked in
                asked.append(request.format)
                return asked.count
            }
            if count == 2 {
                await withCheckedContinuation { continuation in
                    self.held.withLock { $0 = continuation }
                }
            }
            return WalkShareFixture.photo(size: WalkShareMap.pointSize(for: request.format))
        }
    }

    func release() {
        held.withLock { continuation in
            continuation?.resume()
            continuation = nil
        }
    }
}

// swiftlint:enable no_magic_numbers
