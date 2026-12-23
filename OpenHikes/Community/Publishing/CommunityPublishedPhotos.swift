//
//  CommunityPublishedPhotos.swift
//  OpenHikes
//
//  What publishing a submission does to its photographs, and how many the
//  listing may then claim.
//
//  **The count describes the record, and only a rewrite makes a smaller count
//  true.** The rewrite is built from the copies on this device, so it happens
//  only when every photograph arrived: otherwise it would delete the missing
//  one too. Where there is no rewrite, the count is what the record already
//  has, or the row would promise fewer photographs than the hike opens with.
//

import Foundation

nonisolated struct CommunityPublishedPhotos: Equatable, Sendable {
    /// What publishing does to the assets already on the record.
    enum Rewrite: Equatable, Sendable {
        /// Leave them as they are, because nothing was struck off or because
        /// not everything arrived.
        case leaveTheRecordAlone
        /// Rebuild the record's photographs out of these downloaded ones.
        case keepOnly(Set<Int>)
    }

    let rewrite: Rewrite
    /// How many photographs the published listing may say it has: what the
    /// record holds once ``rewrite`` has been applied.
    let count: Int

    /// - Parameters:
    ///   - photosOnRecord: What the submission carries.
    ///   - downloaded: How many of those reached this device.
    ///   - removing: The indexes into the downloaded set the reviewer struck
    ///     off. Ones outside it are ignored.
    init(photosOnRecord: Int, downloaded: Int, removing: Set<Int>) {
        let hasEveryPhoto = downloaded == photosOnRecord
        guard hasEveryPhoto, !removing.isEmpty else {
            rewrite = .leaveTheRecordAlone
            count = photosOnRecord
            return
        }
        let kept = Set(0..<downloaded).subtracting(removing)
        rewrite = .keepOnly(kept)
        count = kept.count
    }
}

// MARK: - What the reviewer is told

/// The two sentences both review screens put under the strip.
nonisolated extension CommunityPublishedPhotos {
    /// Why nothing can be left out, when a download came back short.
    static func incompleteDownload(missing: Int) -> String {
        String(
            localized: """
            \(missing) of this submission’s photos didn’t download, so none \
            can be left out here — leaving one out rewrites the whole set \
            from the copies on this device. Publish it as it is, decline it, \
            or open it again.
            """
        )
    }

    /// What publishing will do to the struck-off photographs, which cannot be
    /// undone.
    static func removalWarning(count: Int) -> String {
        String(
            localized: """
            Publishing deletes the \(count) faded photos from the submission \
            for good. The rest still go.
            """
        )
    }
}
