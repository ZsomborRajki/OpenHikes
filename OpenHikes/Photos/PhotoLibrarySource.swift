//
//  PhotoLibrarySource.swift
//  OpenHikes
//
//  Which photo library the discovery flow reads, and the stub it reads in
//  automation, chosen by launch argument and compiled into DEBUG builds alone.
//
//  A UI test cannot use the real one: the permission prompt is a system alert
//  about somebody's private data, the Simulator holds whatever its last user
//  left there, and none of it was taken during a fixture's hike. Only the
//  library is faked. It answers the window it is *asked* for, so a timeline
//  that asks for the wrong one gets the wrong photographs.
//

import CoreLocation
import Foundation

nonisolated enum PhotoLibrarySource {
    static func reader() -> any PhotoLibraryReading {
        #if DEBUG
        let launch = AppLaunchEnvironment.launch
        if let count = launch.stubbedLibraryPhotoCount {
            return StubPhotoLibrary(assetCount: count, sharedCount: launch.sharedLibraryPhotoCount)
        }
        #endif
        return PhotosLibraryReader()
    }
}

#if DEBUG
import Synchronization
#if os(iOS)
import OpenHikesData
import UIKit
#endif

nonisolated final class StubPhotoLibrary: PhotoLibraryReading {
    private let assetCount: Int
    /// How many of them, from the first, the hiker shares. `nil` is full
    /// access.
    private let sharedCount: Mutex<Int?>

    /// Small, so that a dozen cost nothing to make.
    private static let pixelSide: CGFloat = 640
    private static let quality = 0.8
    private static let hueCount = 8.0

    init(assetCount: Int, sharedCount: Int?) {
        self.assetCount = assetCount
        self.sharedCount = Mutex(sharedCount)
    }

    // Async because the protocol is.
    // swiftlint:disable async_without_await
    /// Answered instead of prompting, so no system alert is raised.
    func requestAccess() async -> PhotoLibraryAccess { currentAccess() }

    func currentAccess() -> PhotoLibraryAccess {
        sharedCount.withLock { $0 == nil ? .granted : .limited }
    }

    /// Shares the rest, and only from a screen the system's picker could have
    /// come up on.
    @MainActor
    func presentLimitedLibraryPicker(from presenter: LimitedLibraryPresenter) async {
        guard presenter.presentingViewController != nil else { return }
        sharedCount.withLock { $0 = assetCount }
    }

    /// Spread evenly across the window, so each lands on a different part of
    /// the route. With no coordinate, the commonest case in a real library, so
    /// that the timeline alone places it.
    func assets(takenIn window: ClosedRange<Date>) async -> [PhotoLibraryAsset] {
        let visibleCount = min(sharedCount.withLock(\.self) ?? assetCount, assetCount)
        let span = window.upperBound.timeIntervalSince(window.lowerBound)
        let step = span / Double(assetCount + 1)
        return (0..<visibleCount).map { index in
            PhotoLibraryAsset(
                localIdentifier: "stub-asset-\(index)",
                createdAt: window.lowerBound.addingTimeInterval(
                    step * Double(index + 1)
                )
            )
        }
    }
    // swiftlint:enable async_without_await

    @concurrent
    func thumbnail(
        for localIdentifier: String,
        maxPixelSize: Int
    ) async -> LoadedPhotoImage? {
        await Self.render(localIdentifier).flatMap { data in
            #if os(iOS)
            UIImage(data: data).map(LoadedPhotoImage.init)
            #else
            nil
            #endif
        }
    }

    @concurrent
    func imageData(for localIdentifier: String) async -> Data? {
        await Self.render(localIdentifier)
    }

    /// The same picture for an identifier for as long as the launch lasts, so a
    /// tile keeps its color between the thumbnail and the import.
    @concurrent
    private static func render(_ localIdentifier: String) async -> Data? {
        #if os(iOS)
        let hue = Double(abs(localIdentifier.hashValue) % Int(hueCount)) / hueCount
        let size = CGSize(width: pixelSide, height: pixelSide)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(hue: hue, saturation: 0.6, brightness: 0.9, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(hue: hue, saturation: 0.9, brightness: 0.4, alpha: 1).setFill()
            context.cgContext.fillEllipse(
                in: CGRect(origin: .zero, size: size).insetBy(
                    dx: pixelSide / 4,
                    dy: pixelSide / 4
                )
            )
        }
        return image.jpegData(compressionQuality: quality)
        #else
        return nil
        #endif
    }
}
#endif
