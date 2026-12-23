//
//  CommunitySharePhotoTally.swift
//  OpenHikes
//
//  How many photographs a send would really carry, and the sentence about the
//  ones it would not. Both send forms ask this, and the number under the strip
//  has to be the number that goes.
//
//  **A row is not a file.** A photo row mirrors between a hiker's devices and
//  its pixels do not, so the upload leaves out what is not here.
//  ``CommunitySharePhotoTally/unsendableCount`` is what the form says about
//  those.
//
//  **The cap comes after the exclusions**, here as in
//  ``CommunityPublisher/selectedPhotos(from:excluding:onThisDevice:)``, so that
//  striking a picture off lets the next one in.
//
//  Apart from the forms, which `Scripts/coverage-exclusions.txt` leaves out of
//  the measured coverage.
//

import Foundation
import OpenHikesData

/// What a send would carry, and what it would leave behind.
///
/// Built on each pass from the list the form has already read, because that
/// list is a sort (*Render isolation, in practice* in `AGENTS.md`). Never
/// stored, or it could go stale against the rows it describes.
struct CommunitySharePhotoTally {
    /// The hiker's own photographs still ticked, before the cap and the disk
    /// have had their say.
    let includedCount: Int
    /// How many of those this device holds the files of, or `nil` while the
    /// disk has not been asked yet.
    let reachableCount: Int?

    /// - Parameters:
    ///   - offered: What the strip draws, as
    ///     ``CommunityPublisher/shareablePhotos(of:)`` returned it for this
    ///     pass: the hiker's *own* photographs, never a community author's.
    ///   - excluded: The ones struck off the strip, by id.
    ///   - files: What ``CommunityPublisher/photosOnThisDevice(among:store:)``
    ///     answered, if it has.
    init(offered: [HikePhoto], excluding excluded: Set<UUID>, files: CommunityPhotoFiles) {
        includedCount = offered.count(where: { !excluded.contains($0.id) })
        reachableCount = switch files {
        case .answered(let here): offered.count(where: { !excluded.contains($0.id) && here.contains($0.id) })
        case .unasked: nil
        }
    }

    /// The number to put in front of the hiker: the length of the list that
    /// goes.
    var count: Int { min(reachableCount ?? includedCount, CommunityPublisher.maximumPhotos) }

    /// How many of the ticked pictures are on another device. Zero until the
    /// disk has answered.
    var unsendableCount: Int {
        guard let reachableCount else { return 0 }
        return includedCount - reachableCount
    }

    /// Whether the disk has answered. A form holds its Send button until then,
    /// because ``count`` is a guess before it.
    var hasCounted: Bool { reachableCount != nil }

    /// Whether there is anything at all to send.
    var hasSomethingToSend: Bool { count > 0 }

    /// What to say about the pictures that are staying behind.
    static func onAnotherDevice(count: Int) -> String {
        String(
            localized: """
            \(count) of this hike’s photos are on the device they were \
            added on, so they can’t be shared from here.
            """
        )
    }
}

/// Which of a hike's photographs this device holds the files of, as far as a
/// send form knows. Not having asked is a case of its own: until the disk
/// answers a form takes every row to have its file, and an empty answer means
/// that none has.
nonisolated enum CommunityPhotoFiles: Equatable, Sendable {
    /// The ids of the photographs whose files are here.
    case answered(Set<UUID>)
    /// The disk has not answered yet.
    case unasked
}

/// Which tiles in a send form's strip go, and which the cap holds back, worked
/// out from the upload's own rule
/// (``CommunityPublisher/selectedPhotos(from:excluding:onThisDevice:)``).
///
/// A ticked tile with no file here holds no place under the cap, so it is never
/// over the limit. It reads as ``Choice/shared``, and the picture itself says
/// that it is not on this device (``PhotoUnavailability/notOnThisDevice``).
///
/// A form builds it once in its own body and hands it to the strip and the
/// gallery. In the gallery's body it would be built on every page turned.
nonisolated struct CommunitySharePhotoChoices: Sendable {
    /// What a tile's tick says.
    enum Choice: Equatable, Sendable {
        /// Ticked, with a file here, and past the cap: it will not go.
        case overTheLimit
        /// Ticked, and the cap has room for it.
        case shared
        /// Struck off by the hiker, or by the form for a picture already sent.
        case struckOff
    }

    /// The strip's list, in its order, which is the gallery's pages too.
    let photos: [HikePhoto]
    /// Where each photograph stands in ``photos``.
    private let positions: [UUID: Int]
    /// The ones struck off, by id.
    let excluded: Set<UUID>
    private let overTheLimit: Set<UUID>
    /// How many of the tiles go.
    let sharedCount: Int

    /// - Parameters:
    ///   - photos: The strip's list, in its order.
    ///   - excluded: The ones struck off, by id.
    ///   - files: What the disk answered, if it has. Until then every row is
    ///     taken to have its file.
    init(photos: [HikePhoto], excluding excluded: Set<UUID>, files: CommunityPhotoFiles) {
        let here: Set<UUID> = switch files {
        case .answered(let ids): ids
        case .unasked: Set(photos.map(\.id))
        }
        let going = CommunityPublisher.selectedPhotos(
            from: photos,
            excluding: excluded,
            onThisDevice: here
        )
        let goingIDs = Set(going.map(\.id))
        self.photos = photos
        positions = Dictionary(zip(photos.map(\.id), photos.indices)) { first, _ in first }
        self.excluded = excluded
        sharedCount = going.count
        overTheLimit = Set(
            photos.lazy
                .filter { !excluded.contains($0.id) && here.contains($0.id) && !goingIDs.contains($0.id) }
                .map(\.id)
        )
    }

    /// Where the photograph `id` stands among ``photos``, or `nil`.
    func index(of id: UUID) -> Int? { positions[id] }

    func choice(for photo: HikePhoto) -> Choice {
        if excluded.contains(photo.id) { return .struckOff }
        return overTheLimit.contains(photo.id) ? .overTheLimit : .shared
    }
}
