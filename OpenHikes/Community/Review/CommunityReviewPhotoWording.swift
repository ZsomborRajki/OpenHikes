//
//  CommunityReviewPhotoWording.swift
//  OpenHikes
//
//  The two sentences both review screens put under the strip
//  (``CommunityReviewPhotoStrip``). Apart from the view, so that a suite can
//  read the words.
//

import Foundation

nonisolated enum CommunityReviewPhotoWording {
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
