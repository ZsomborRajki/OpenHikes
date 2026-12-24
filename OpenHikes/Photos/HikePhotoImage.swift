//
//  HikePhotoImage.swift
//  OpenHikes
//
//  Getting a decoded image from ``HikePhotoStore`` to a SwiftUI view without
//  decoding it on the main thread.
//

import Foundation
import OpenHikesData

/// A decoded image on its way back to the main actor. A box, so that what
/// differs between the platforms about an image's sendability is said once,
/// below.
nonisolated struct LoadedPhotoImage {
    let image: PhotoImage
}

/// A frame on its way *out* of the camera.
nonisolated struct CapturedFrame {
    let image: PhotoImage
    /// When the shutter fired, as the camera reported it, or `nil` when it
    /// reported nothing readable. It travels with the frame because a `UIImage`
    /// carries no metadata, and the camera hands its dictionary over once — see
    /// ``CameraCaptureMetadata``.
    let capturedAt: Date?

    init(image: PhotoImage, capturedAt: Date? = nil) {
        self.image = image
        self.capturedAt = capturedAt
    }
}

#if canImport(UIKit)
// Checked, because `UIImage` is declared `NS_SWIFT_SENDABLE`: a stored property
// added above that is not `Sendable` is then a build error.
extension LoadedPhotoImage: Sendable {}
extension CapturedFrame: Sendable {}
#elseif canImport(AppKit)
// `NSImage` carries no such declaration. The image is decoded before the box is
// built and never written to again. Nothing builds this branch today.
extension LoadedPhotoImage: @unchecked Sendable {}
extension CapturedFrame: @unchecked Sendable {}
#endif

/// What ``HikePhotoLoader`` asks of a photo's files. A protocol so a suite can
/// hold a decode mid-flight, which is when the loader's cancellation matters.
nonisolated protocol HikePhotoReading: Sendable {
    func thumbnail(for photo: HikePhoto) -> PhotoImage?
    func displayImage(for photo: HikePhoto) -> PhotoImage?
    func hasImage(for photo: HikePhoto) -> Bool
    /// Fetches again the file of a photograph that has gone from this device —
    /// see ``HikePhotoStore/restore(_:)``.
    @concurrent
    func restore(_ photo: HikePhoto) async -> PhotoRestore
}

nonisolated extension HikePhotoReading {
    /// Nothing, for reads that hold their pictures in memory: a suite's.
    @concurrent
    func restore(_ photo: HikePhoto) async -> PhotoRestore { .unrestorable }
}

nonisolated extension HikePhotoStore: HikePhotoReading {}

/// The two reads a photo view makes, each on the concurrent executor.
///
/// `@concurrent` rather than `Task.detached`, so the cancellation of a view's
/// `.task(id:)` reaches them. That only skips a decode that has not started:
/// ImageIO's cannot be interrupted, so a finished decode is dropped instead. It
/// is dropped twice, because a cancellation can arrive during the decode, which
/// the reads ask about once the store is done, or during the hop back, which
/// the `show:` forms ask about on the main actor.
nonisolated enum HikePhotoLoader {
    /// The strip's read, and the map callout's.
    @concurrent
    static func thumbnail(
        for photo: HikePhoto,
        in store: some HikePhotoReading
    ) async -> PhotoDisplay {
        guard !Task.isCancelled else { return .loading }
        guard let image = store.thumbnail(for: photo) else {
            return settled(await missing(photo, in: store) { store.thumbnail(for: photo) })
        }
        return settled(.ready(LoadedPhotoImage(image: image)))
    }

    /// The viewer's read: the full picture. A cancelled task reports
    /// ``PhotoDisplay/loading``, because nothing was observed about the file.
    @concurrent
    static func display(
        for photo: HikePhoto,
        in store: some HikePhotoReading
    ) async -> PhotoDisplay {
        guard !Task.isCancelled else { return .loading }
        guard let image = store.displayImage(for: photo) else {
            return settled(await missing(photo, in: store) { store.displayImage(for: photo) })
        }
        return settled(.ready(LoadedPhotoImage(image: image)))
    }

    /// The strip's read, handed to `show` only while the task that asked still
    /// owns what it shows.
    ///
    /// SwiftUI starts the next task without waiting for the one it cancelled,
    /// so an older answer can come back after the newer one has been drawn, and
    /// would stay. The check and the write are both on the main actor, where
    /// SwiftUI cancels, so no cancellation comes between them.
    @MainActor
    static func thumbnail(
        for photo: HikePhoto,
        in store: some HikePhotoReading,
        show: (PhotoDisplay) -> Void
    ) async {
        let answer = await thumbnail(for: photo, in: store)
        guard !Task.isCancelled else { return }
        show(answer)
    }

    /// The viewer's read, handed to `show` in the same way. See
    /// ``thumbnail(for:in:show:)``.
    @MainActor
    static func display(
        for photo: HikePhoto,
        in store: some HikePhotoReading,
        show: (PhotoDisplay) -> Void
    ) async {
        let answer = await display(for: photo, in: store)
        guard !Task.isCancelled else { return }
        show(answer)
    }

    /// The strip's picture if its file is on this device, and `nil` if not:
    /// nothing is downloaded for it, and a cancelled task gets it too.
    @concurrent
    static func storedThumbnail(
        for photo: HikePhoto,
        in store: some HikePhotoReading
    ) async -> LoadedPhotoImage? {
        store.thumbnail(for: photo).map { LoadedPhotoImage(image: $0) }
    }

    /// `answer`, unless the task that asked was cancelled while the store
    /// worked on it.
    private static func settled(_ answer: PhotoDisplay) -> PhotoDisplay {
        Task.isCancelled ? .loading : answer
    }

    /// What a read that came back empty shows: why, or for a copy of a
    /// Wikimedia Commons photograph, the only one something else still holds,
    /// the picture downloaded again and read with `read`.
    private static func missing(
        _ photo: HikePhoto,
        in store: some HikePhotoReading,
        reading read: () -> PhotoImage?
    ) async -> PhotoDisplay {
        let reason = unavailability(of: photo, in: store)
        // Another view's download has just written the file.
        if reason == .unreadable, let image = read() {
            return .ready(LoadedPhotoImage(image: image))
        }
        guard reason == .notOnThisDevice, photo.license != nil, !Task.isCancelled else {
            return .unavailable(reason)
        }
        let outcome = await store.restore(photo)
        // Whatever became of this request, another view's can have brought the
        // file while it was out.
        if let image = read() { return .ready(LoadedPhotoImage(image: image)) }
        switch outcome {
        case .restored:
            // On this device now, and it would not decode.
            return .unavailable(.unreadable)
        case .refused:
            return .unavailable(.goneFromCommons)
        case .unanswered:
            return .unavailable(.notDownloaded)
        case .unrestorable:
            return .unavailable(reason)
        }
    }

    /// Why there is no picture, as far as the row and the disk can say. Asked
    /// only once a decode has failed, so a picture that draws never pays for
    /// the `fileExists`.
    private static func unavailability(
        of photo: HikePhoto,
        in store: some HikePhotoReading
    ) -> PhotoUnavailability {
        // From the row alone: such a row never had a file, and
        // ``PhotoUnavailability/notOnThisDevice`` would send the hiker to look
        // for it on another device.
        if photo.recordsPlaceOnly { return .placeOnly }
        return store.hasImage(for: photo) ? .unreadable : .notOnThisDevice
    }
}

/// Why a photo the hike still lists cannot be drawn.
nonisolated enum PhotoUnavailability: Sendable {
    /// A copy of a Wikimedia Commons photograph whose file is not here, which
    /// Commons no longer offers: deleted there, or no longer a photograph
    /// under a licence this app can honour. Nothing will bring it back, so
    /// the row is the hiker's to remove.
    case goneFromCommons
    /// A Wikimedia Commons copy with no file here, which could not be
    /// downloaded again just now, and is worth asking for again.
    case notDownloaded
    /// No file under the name the row claims, which is the ordinary state on
    /// every device but the one the photo was added on. Photo files stay on
    /// their device by decision: see *Settled decisions* in `AGENTS.md`.
    case notOnThisDevice
    /// The row came out of a `<wpt>` in an imported GPX file and never was a
    /// picture, so there is nothing to find on any device. See
    /// ``HikePhoto/isPlaceOnly``.
    case placeOnly
    /// A file is there and could not be decoded: bytes still arriving from a
    /// restore, or a truncated write. Worth asking about again.
    case unreadable
}

/// How a missing photograph looks and sounds, the same in the strip's tile, the
/// map's callout and the gallery's page.
nonisolated extension PhotoUnavailability {
    /// The glyph that stands in for the photograph.
    var symbolName: String {
        switch self {
        case .goneFromCommons: "photo.badge.exclamationmark"
        case .notDownloaded: "icloud.and.arrow.down"
        case .notOnThisDevice: "icloud.slash"
        case .placeOnly: "mappin.and.ellipse"
        case .unreadable: "exclamationmark.triangle"
        }
    }

    /// `name`, with why there is no picture to see, for VoiceOver.
    func spoken(after name: String) -> String {
        switch self {
        case .goneFromCommons: String(localized: "\(name), no longer on Wikimedia Commons")
        case .notDownloaded: String(localized: "\(name), not downloaded")
        case .notOnThisDevice: String(localized: "\(name), not on this device")
        case .placeOnly: String(localized: "\(name), place only, no photo in the file")
        case .unreadable: String(localized: "\(name), unavailable")
        }
    }
}

/// What one page of the full-screen viewer, or one tile of the strip, is
/// showing. Not an optional image: `nil` could not tell a decode still to come
/// from a file that is not there, and the second would spin forever.
nonisolated enum PhotoDisplay: Sendable {
    /// A decode is in flight, or its task was cancelled.
    case loading
    case ready(LoadedPhotoImage)
    /// There is no picture, and why. Final until the file comes back or the row
    /// goes.
    case unavailable(PhotoUnavailability)
}
