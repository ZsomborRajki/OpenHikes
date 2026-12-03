//
//  ScreenshotUITests+MapPixels.swift
//  OpenHikesUITests
//
//  The recording is a drawn overlay with no accessibility element. Measure
//  its red stroke in the actual capture so framing can stop when the line
//  fits, instead of assuming a zoom level or panning by a fixed screen share.
//

import CoreGraphics
import UIKit
import XCTest

extension ScreenshotUITests {
    private static let recordingRedFloor: UInt8 = 230
    private static let recordingOtherChannelCeiling: UInt8 = 110
    private static let terrainColorSpread: UInt8 = 25
    private static let terrainSampleStride = 4
    private static let minimumTerrainFraction = 0.6
    private static let placeholderRed = 249
    private static let placeholderGreen = 245
    private static let placeholderBlue = 237
    private static let placeholderTolerance = 2
    // Stadia Outdoors has pale terrain near the loading-grid color. The
    // nearby frame's OSM/Apple palette does not, so it can reject the 2%
    // missing corner tile that passes the general 4% limit.
    private static let maximumPlaceholderFraction = 0.04
    private static let maximumSmallPatchFraction = 0.01
    // What a map view in dark appearance draws where a tile has not come:
    // 43, 45, 47, measured under OpenHikes Terrain Dark while it loaded,
    // where it was four fifths of the map. A dark map's own ground is as
    // dark and nearly as neutral (its land is 28, 30, 32 and a built-up
    // area 39, 40, 42), so the grid is told from it by this one color and
    // nothing looser: the rule a light map is held to counts a dark map's
    // towns and rock as grid.
    private static let darkGridRed = 43
    private static let darkGridGreen = 45
    private static let darkGridBlue = 47
    private static let darkGridTolerance = 1
    private static let mapSampleInset: CGFloat = 12
    private static let locationPulseRadius: CGFloat = 64
    // The flat grey MapKit draws past the last ground of a tilted map is
    // 99, 99, 99. Rock under hillshading is as dark, and never as even:
    // 126, 128, 120. A row has it where that grey runs unbroken for 24
    // points, which the edge of a status bar's glyph never does and the thin
    // end of the band's ragged edge still does.
    private static let farEdgeGray: ClosedRange<UInt8> = 80...120
    private static let farEdgeChannelSpread: UInt8 = 2
    private static let farEdgeRun = 6
    private static let farEdgeProbeDepth = 120
    private static let farEdgeProbeStride = 4

    private static func isDarkMapGrid(_ channels: ArraySlice<UInt8>) -> Bool {
        zip(channels, [darkGridRed, darkGridGreen, darkGridBlue])
            .allSatisfy { abs(Int($0) - $1) <= darkGridTolerance }
    }

    @MainActor
    private func screenshotPixels(on display: ScreenshotDisplay) -> (bytes: [UInt8], width: Int, height: Int)? {
        let shot = display.screen.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let normalized = UIGraphicsImageRenderer(size: shot.size, format: format).image { _ in
            shot.draw(in: CGRect(origin: .zero, size: shot.size))
        }
        guard let image = normalized.cgImage else { return nil }
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return nil }
        return (pixels, width, height)
    }

    /// Palette and signature describe the same rendered frame. Two separate
    /// screenshots could straddle the redraw we are trying to wait for.
    @MainActor
    func screenshotMapSample(
        in app: XCUIApplication,
        on display: ScreenshotDisplay,
        map: ScreenshotMap,
        requireTerrain: Bool = false,
        rejectSmallLoadingPatches: Bool = false
    ) -> (hasTiles: Bool, signature: Int)? {
        guard let image = screenshotPixels(on: display) else { return nil }
        let area = openMapArea(in: app)
        let region = area.insetBy(dx: Self.mapSampleInset, dy: Self.mapSampleInset)
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !region.isEmpty else { return nil }
        var terrain = 0
        var placeholder = 0
        var samples = 0
        var signature = Hasher()
        let location = screenshotUserLocation(in: app)
        let center = location.exists ? CGPoint(x: location.frame.midX.rounded(), y: location.frame.midY.rounded()) : nil
        // Hash the center, not its animated accessibility bounds: camera or
        // location movement must still restart the quiet interval.
        signature.combine(center?.x)
        signature.combine(center?.y)
        let pulse = center.map { point in
            CGRect(x: point.x, y: point.y, width: 0, height: 0)
                .insetBy(dx: -Self.locationPulseRadius, dy: -Self.locationPulseRadius)
        } ?? .null
        for row in stride(from: Int(region.minY), to: Int(region.maxY), by: Self.terrainSampleStride) {
            for column in stride(from: Int(region.minX), to: Int(region.maxX), by: Self.terrainSampleStride) {
                if pulse.contains(CGPoint(x: column, y: row)) { continue }
                let offset = (row * image.width + column) * 4
                let channels = image.bytes[offset..<(offset + 3)]
                for channel in channels { signature.combine(channel) }
                let lightGrid = abs(Int(image.bytes[offset]) - Self.placeholderRed) <= Self.placeholderTolerance
                    && abs(Int(image.bytes[offset + 1]) - Self.placeholderGreen) <= Self.placeholderTolerance
                    && abs(Int(image.bytes[offset + 2]) - Self.placeholderBlue) <= Self.placeholderTolerance
                // Apple Maps follows the appearance. Its dark loading grid
                // is neutral gray; loaded land and water have a color tint.
                let high = channels.max() ?? 0
                let low = channels.min() ?? 0
                let neutralGrid = high <= 60 && high - low <= 6
                if map.isDark ? Self.isDarkMapGrid(channels) : lightGrid || neutralGrid {
                    placeholder += 1
                }
                if high - low > Self.terrainColorSpread {
                    terrain += 1
                }
                samples += 1
            }
        }
        let maximum = rejectSmallLoadingPatches ? Self.maximumSmallPatchFraction : Self.maximumPlaceholderFraction
        // A dark map's woods are too dark to pass for coloured land by
        // their spread, so only a light map can be asked for terrain.
        let wantsTerrain = requireTerrain && !map.isDark
        let hasTiles = samples > 0
            && (!wantsTerrain || Double(terrain) / Double(samples) >= Self.minimumTerrainFraction)
            && Double(placeholder) / Double(samples) < maximum
        return (hasTiles, signature.finalize())
    }

    /// Every pixel of the capture, on the map sample's stride, as one hash:
    /// what a frame whose map is not most of the picture waits on to stop
    /// changing.
    @MainActor
    func screenshotSignature(on display: ScreenshotDisplay) -> Int? {
        guard let image = screenshotPixels(on: display) else { return nil }
        var signature = Hasher()
        for row in stride(from: 0, to: image.height, by: Self.terrainSampleStride) {
            for column in stride(from: 0, to: image.width, by: Self.terrainSampleStride) {
                let offset = (row * image.width + column) * 4
                for channel in image.bytes[offset..<(offset + 3)] { signature.combine(channel) }
            }
        }
        return signature.finalize()
    }

    /// How deep the flat grey past a tilted map's last ground reaches down
    /// from the top of the open map, in points, or zero where there is none.
    @MainActor
    func screenshotMapFarEdgeDepth(in app: XCUIApplication, on display: ScreenshotDisplay) -> CGFloat {
        guard let image = screenshotPixels(on: display) else { return 0 }
        let band = openMapArea(in: app)
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !band.isEmpty else { return 0 }
        let top = Int(band.minY)
        let bottom = min(top + Self.farEdgeProbeDepth, Int(band.maxY))
        let columns = Array(stride(from: Int(band.minX), to: Int(band.maxX), by: Self.farEdgeProbeStride))
        let rows = Array(stride(from: top, to: bottom, by: Self.farEdgeProbeStride))
        let deepest = rows.last { row in
            var run = 0
            return columns.contains { column in
                let offset = (row * image.width + column) * 4
                let channels = image.bytes[offset..<(offset + 3)]
                let high = channels.max() ?? 0
                let isFarEdge = high - (channels.min() ?? 0) <= Self.farEdgeChannelSpread
                    && Self.farEdgeGray.contains(high)
                run = isFarEdge ? run + 1 : 0
                return run >= Self.farEdgeRun
            }
        }
        return deepest.map { CGFloat($0 - top + Self.farEdgeProbeStride) } ?? 0
    }

    @MainActor
    func recordedLineBounds(within area: CGRect, on display: ScreenshotDisplay) -> CGRect? {
        guard let image = screenshotPixels(on: display) else { return nil }
        let width = image.width
        let height = image.height
        let pixels = image.bytes
        let region = area.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !region.isEmpty else { return nil }
        var left = width
        var top = height
        var right = 0
        var bottom = 0
        for row in Int(region.minY)..<Int(region.maxY) {
            for column in Int(region.minX)..<Int(region.maxX) {
                let offset = (row * width + column) * 4
                // The recording's system red; OSM's brown paths and muted
                // red labels do not pass this threshold.
                guard pixels[offset] > Self.recordingRedFloor,
                      pixels[offset + 1] < Self.recordingOtherChannelCeiling,
                      pixels[offset + 2] < Self.recordingOtherChannelCeiling else {
                    continue
                }
                left = min(left, column)
                right = max(right, column)
                top = min(top, row)
                bottom = max(bottom, row)
            }
        }
        guard right > left, bottom > top else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }
}
