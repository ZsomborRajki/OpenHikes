//
//  SeededPhotoFixture.swift
//  OpenHikes
//
//  Photos for a hike nobody photographed, behind `--ui-test-seed-photos=N`: the
//  Simulator has no camera, and the library picker is a system process a test
//  cannot drive. Only the pixels are made up. The bytes go through
//  ``HikePhotoImport`` and the real ``HikePhotoStore``.
//

import CoreLocation
import Foundation

#if DEBUG
#if os(iOS)
import OpenHikesData
import UIKit
#endif

nonisolated enum SeededPhotoFixture {
    /// A 12 MP phone still, so that a decode costs what a real photo's does.
    private static let pixelWidth = 4032.0
    private static let pixelHeight = 3024.0
    private static let pixelSize = CGSize(width: pixelWidth, height: pixelHeight)
    private static let quality = 0.9
    private static let shapesPerImage = 60
    /// Enough that eight tiles are visibly eight photos.
    private static let hueCount = 12
    private static let backgroundSaturation = 0.5
    private static let backgroundBrightness = 0.9
    private static let shapeSaturation = 0.8
    private static let shapeBrightness = 0.7
    private static let shapeOpacity = 0.5
    /// Shapes span up to a third of the frame.
    private static let shapeExtent = 3.0
    private static let goldenOffset: UInt64 = 0x9E37_79B9_7F4A_7C15
    private static let randomMultiplier: UInt64 = 6_364_136_223_846_793_005
    private static let randomIncrement: UInt64 = 1_442_695_040_888_963_407
    private static let randomMask: UInt64 = 0xFFFF

    /// Spaced along the route, so that each photo has a pin of its own.
    @MainActor
    static func attach(
        _ request: SeededPhotoRequest,
        to hike: Hike,
        store: HikePhotoStore = .shared
    ) async {
        guard request.count > 0 else { return }
        let coordinates = anchors(count: request.count, along: hike.route)
        let place = hike.orderedPlaces.first?.id
        for index in 0..<request.count {
            guard let data = await encodedImage(index: index) else { continue }
            guard let photo = await HikePhotoImport.add(
                data,
                to: hike,
                coordinate: coordinates[index],
                placeID: index < request.placeCount ? place : nil,
                store: store
            ) else { continue }
            let lastFile = index == request.count - 1 ? request.lastFile : nil
            switch request.omitsFiles ? .missing : lastFile {
            case .missing: await removeFiles(for: photo, from: store)
            case .unreadable: await spoilFile(for: photo, in: store)
            case nil: break
            }
        }
    }

    /// As on a device the photo was not added on.
    @concurrent
    private static func removeFiles(for photo: HikePhoto, from store: HikePhotoStore) async {
        store.remove([HikePhotoStore.PhotoFiles(photo)])
    }

    @concurrent
    private static func spoilFile(for photo: HikePhoto, in store: HikePhotoStore) async {
        store.remove([HikePhotoStore.PhotoFiles(photo)])
        try? Data("not a photograph".utf8).write(to: store.url(for: photo))
    }

    /// `nil`s with no route to pin to, which the gallery has to draw too.
    private static func anchors(
        count: Int,
        along route: [RouteCoordinate]
    ) -> [CLLocationCoordinate2D?] {
        guard !route.isEmpty else {
            return Array(repeating: nil, count: count)
        }
        return (0..<count).map { index in
            let position = route.count * index / count
            let point = route[min(position, route.count - 1)]
            return CLLocationCoordinate2D(
                latitude: point.latitude,
                longitude: point.longitude
            )
        }
    }

    /// - Parameter size: Smaller for a caller that encodes these every time a
    ///   screen opens.
    @concurrent
    static func encodedImage(index: Int, size: CGSize = pixelSize) async -> Data? {
        #if os(iOS)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            draw(index: index, in: context.cgContext, size: size)
        }
        return image.jpegData(compressionQuality: quality)
        #else
        return nil
        #endif
    }

    #if os(iOS)
    private static func draw(index: Int, in context: CGContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        let hue = Double(index % hueCount) / Double(hueCount)
        context.setFillColor(
            UIColor(
                hue: hue,
                saturation: backgroundSaturation,
                brightness: backgroundBrightness,
                alpha: 1
            ).cgColor
        )
        context.fill(bounds)

        // Reproducible: an index always draws the same bytes.
        var seed = UInt64(index &+ 1) &* goldenOffset
        for shape in 0..<shapesPerImage {
            seed = seed &* randomMultiplier &+ randomIncrement
            let unit = { (shift: UInt64) in
                Double((seed >> shift) & randomMask) / Double(randomMask)
            }
            let rect = CGRect(
                x: unit(0) * bounds.width,
                y: unit(16) * bounds.height,
                width: unit(32) * bounds.width / shapeExtent,
                height: unit(48) * bounds.height / shapeExtent
            )
            context.setFillColor(
                UIColor(
                    hue: (hue + Double(shape) / Double(shapesPerImage))
                        .truncatingRemainder(dividingBy: 1),
                    saturation: shapeSaturation,
                    brightness: shapeBrightness,
                    alpha: shapeOpacity
                ).cgColor
            )
            context.fillEllipse(in: rect)
        }
    }
    #endif
}
#endif
