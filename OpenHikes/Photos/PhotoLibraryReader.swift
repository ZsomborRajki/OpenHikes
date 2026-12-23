//
//  PhotoLibraryReader.swift
//  OpenHikes
//
//  The one place this app reads the system photo library, and asks to.
//
//  Everything else about photos needs no read permission: `PhotosPicker` runs
//  out of process, and ``PhotoLibraryWriter`` asks for add-only. *Find Photos*
//  cannot do without it, because it asks which assets were created between two
//  moments.
//
//  So the request is made when the user taps the button that needs it, never at
//  launch, and the fetch is narrowed to the walk's own window. Limited access
//  is a full answer about the chosen subset, and never a dead end:
//  ``PhotoLibraryReading`` also raises the system's picker for that subset.
//

import CoreLocation
import Foundation
import os
import Photos
// `presentLimitedLibraryPicker` is declared on `PHPhotoLibrary` but lives in
// PhotosUI, and is invisible without this import.
import PhotosUI
import Synchronization

/// What the library will let this app do.
nonisolated enum PhotoLibraryAccess: Sendable {
    case denied
    case granted
    /// The user picked a subset of their library to share, and the fetch sees
    /// only that, so a screen that finds nothing must not claim nothing exists.
    /// See ``PhotoLibraryReading/presentLimitedLibraryPicker(from:)``.
    case limited
    /// Refused by policy, a managed device or Screen Time, so there is nothing
    /// to offer.
    case restricted

    var allowsReading: Bool {
        switch self {
        case .granted, .limited: true
        case .denied, .restricted: false
        }
    }
}

/// Reading the photo library, as the discovery flow needs it. A protocol
/// because a `PHAsset` cannot be constructed and the authorization prompt
/// cannot be answered from a test.
protocol PhotoLibraryReading: Sendable {
    /// Asks for read access, prompting if this is the first time.
    func requestAccess() async -> PhotoLibraryAccess

    /// What the app may do *right now*, without prompting. Asked after a fetch:
    /// access taken away underneath one makes it answer an empty array, like a
    /// walk nobody photographed.
    func currentAccess() -> PhotoLibraryAccess

    /// Every photo created inside `window`, oldest first.
    func assets(takenIn window: ClosedRange<Date>) async -> [PhotoLibraryAsset]

    /// Puts the system's own picker for the shared subset on screen, and
    /// returns once the user has closed it. Only meaningful under
    /// ``PhotoLibraryAccess/limited``.
    @MainActor
    func presentLimitedLibraryPicker(from presenter: LimitedLibraryPresenter) async

    /// A square-ish image for the review grid, no larger than it draws.
    ///
    /// `@concurrent` on the requirement, because off the main actor is the
    /// contract: the reader looks the asset up with a synchronous query, and a
    /// bare `nonisolated async` function would run it on the main thread as the
    /// grid scrolls.
    @concurrent
    func thumbnail(
        for localIdentifier: String,
        maxPixelSize: Int
    ) async -> LoadedPhotoImage?

    /// The asset's own bytes, EXIF included, for the copy written into the
    /// hike. `@concurrent` for the reason ``thumbnail(for:maxPixelSize:)`` is.
    @concurrent
    func imageData(for localIdentifier: String) async -> Data?
}

/// The shipping implementation, on top of PhotoKit.
nonisolated struct PhotosLibraryReader: PhotoLibraryReading {
    static let logger = Logger(
        subsystem: "OpenHikes",
        category: "PhotoLibraryRead"
    )

    /// Only what the user's own devices put there: a shared album can hold
    /// photographs of somebody else's walk taken during this one.
    private static let sourceTypes: PHAssetSourceType = [.typeUserLibrary]

    func requestAccess() async -> PhotoLibraryAccess {
        Self.access(
            of: await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        )
    }

    func currentAccess() -> PhotoLibraryAccess {
        Self.access(of: PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    /// The completion-handler overload: `presentLimitedLibraryPicker(from:)`
    /// alone returns the instant the picker is on screen, and the reason to
    /// raise it is to look again *afterwards*. A `PHPhotoLibraryChangeObserver`
    /// would have to be torn down with the screen, or leak into every later
    /// library change.
    ///
    /// What the handler reports is dropped. It carries additions only, and the
    /// same picker can take access *away*, so only a new search says what can
    /// now be seen.
    @MainActor
    func presentLimitedLibraryPicker(from presenter: LimitedLibraryPresenter) async {
        #if os(iOS)
        guard let controller = presenter.presentingViewController else {
            Self.logger.error(
                "Limited-library picker skipped: nothing on screen to present it from."
            )
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = ResumeOnce(continuation)
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller) { _ in
                gate.resume(())
            }
        }
        #endif
    }

    func assets(takenIn window: ClosedRange<Date>) async -> [PhotoLibraryAsset] {
        await Self.fetchAssets(takenIn: window)
    }

    @concurrent
    func thumbnail(
        for localIdentifier: String,
        maxPixelSize: Int
    ) async -> LoadedPhotoImage? {
        guard let asset = Self.asset(localIdentifier) else { return nil }
        let options = PHImageRequestOptions()
        // The picture may only exist in iCloud, and the alternative is a grid
        // of grey squares for anyone with optimized storage.
        options.isNetworkAccessAllowed = true
        // One callback, and the full-quality one. `.opportunistic` delivers a
        // placeholder first, which is a second resume of the continuation
        // below, and a crash.
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        let size = CGSize(width: maxPixelSize, height: maxPixelSize)
        return await withCheckedContinuation { continuation in
            let gate = ResumeOnce(continuation)
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: size,
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                gate.resume(image.map(LoadedPhotoImage.init))
            }
        }
    }

    @concurrent
    func imageData(for localIdentifier: String) async -> Data? {
        guard let asset = Self.asset(localIdentifier) else { return nil }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        // The unedited original would discard a crop or an adjustment the user
        // made in Photos.
        options.version = .current
        return await withCheckedContinuation { continuation in
            let gate = ResumeOnce(continuation)
            PHImageManager.default().requestImageDataAndOrientation(
                for: asset,
                options: options
            ) { data, _, _, info in
                if data == nil {
                    let error = info?[PHImageErrorKey] as? Error
                    Self.logger.error(
                        """
                        Could not read a library photo: \
                        \(error?.localizedDescription ?? "no data", privacy: .public)
                        """
                    )
                }
                gate.resume(data)
            }
        }
    }

    // MARK: - PhotoKit

    /// Off the main thread by contract: a fetch walks the library's index.
    @concurrent
    private static func fetchAssets(
        takenIn window: ClosedRange<Date>
    ) async -> [PhotoLibraryAsset] {
        assertOffMainThread("Photo library fetches must stay off the main thread")
        let options = PHFetchOptions()
        // Narrowed here rather than filtered afterwards, so the library reads a
        // walk's worth of index entries and not a lifetime's.
        // swiftlint:disable:next legacy_objc_type
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@",
            window.lowerBound as NSDate, // swiftlint:disable:this legacy_objc_type
            window.upperBound as NSDate // swiftlint:disable:this legacy_objc_type
        )
        options.sortDescriptors = [
            NSSortDescriptor(key: "creationDate", ascending: true),
        ]
        options.includeAssetSourceTypes = Self.sourceTypes
        let fetched = PHAsset.fetchAssets(with: .image, options: options)
        var assets: [PhotoLibraryAsset] = []
        assets.reserveCapacity(fetched.count)
        fetched.enumerateObjects { asset, _, _ in
            // An asset with no creation date cannot be placed on a walk by
            // clock.
            guard let createdAt = asset.creationDate else { return }
            assets.append(
                PhotoLibraryAsset(
                    localIdentifier: asset.localIdentifier,
                    createdAt: createdAt,
                    coordinate: asset.location?.coordinate
                )
            )
        }
        return assets
    }

    /// A synchronous query against the library's database, so off the main
    /// thread like ``fetchAssets(takenIn:)``.
    private static func asset(_ localIdentifier: String) -> PHAsset? {
        assertOffMainThread("Photo library asset lookups must stay off the main thread")
        return PHAsset.fetchAssets(
            withLocalIdentifiers: [localIdentifier],
            options: nil
        ).firstObject
    }

    /// Internal so a test can reach it without driving the real authorization
    /// prompt.
    static func access(of status: PHAuthorizationStatus) -> PhotoLibraryAccess {
        switch status {
        case .authorized: .granted
        case .limited: .limited
        case .restricted: .restricted
        case .denied, .notDetermined: .denied
        @unknown default: .denied
        }
    }
}

/// Resumes a continuation at most once. PhotoKit documents a single callback
/// for `.highQualityFormat`, but that promise is another process's, and a
/// second resume is a crash.
///
/// Internal so a test can resume twice.
nonisolated final class ResumeOnce<Value: Sendable>: Sendable {
    private let continuation: CheckedContinuation<Value, Never>
    private let hasResumed = Mutex(false)

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value) {
        let isFirst = hasResumed.withLock { resumed in
            defer { resumed = true }
            return !resumed
        }
        guard isFirst else { return }
        continuation.resume(returning: value)
    }
}
