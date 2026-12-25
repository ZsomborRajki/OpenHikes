//
//  CommunityReviewOutcome.swift
//  OpenHikes
//
//  What a reviewer still has to hear about a decision or a takedown, in the
//  words the screens and the *Community* list both say it in.
//

import Foundation

/// A decision or a takedown that failed, or a takedown that got half way.
/// ``CommunityReviewQueue/outcomes`` holds it, because the answer can come
/// after the reviewer has left the screen that asked.
nonisolated struct CommunityReviewOutcome: Equatable, Identifiable, Sendable {
    enum Ending: Equatable, Sendable {
        /// A takedown failed before it removed anything.
        case notTakenDown
        /// A publish or a decline failed.
        case undecided
        /// The record `publishedID` is deleted, and the submission behind it is
        /// not.
        case unfinished(publishedID: String)
    }

    let kind: CommunityUploadKind
    let submissionID: String
    /// The hike's title, or who sent the photographs, which may be empty.
    let name: String
    let ending: Ending
    let failure: CommunityFailure
    /// Whether the reviewer has dismissed it. Only an unfinished takedown is
    /// kept after that.
    var isRead = false

    var id: String { submissionID }

    var isUnfinished: Bool {
        if case .unfinished = ending { true } else { false }
    }
}

extension CommunityReviewOutcome {
    var title: String {
        switch (ending, kind) {
        case (.undecided, _): String(localized: "Couldn’t finish")
        case (.notTakenDown, .route): String(localized: "Couldn’t take it down")
        case (.notTakenDown, .photos): String(localized: "Couldn’t take them down")
        case (.unfinished, _): String(localized: "Taken down, but not deleted")
        }
    }

    /// What to do next, and for an unfinished takedown what is left. It has to
    /// be finished while the app is open, because nothing on the server or on
    /// this device leads back to the submission.
    var message: String {
        let told = ending == .notTakenDown ? failure : failure.aboutSubmission
        let advice = told.recoverySuggestion ?? told.localizedDescription
        guard isUnfinished else { return advice }
        return switch kind {
        case .route:
            String(localized: """
            The hike no longer appears for anybody, but the copy stored with its \
            submission couldn’t be deleted. \(advice) To finish, take it down again \
            before you close the app.
            """)
        case .photos:
            String(localized: """
            The photos are off the hike for everybody, but the copy stored with their \
            submission couldn’t be deleted. \(advice) To finish, take them down again \
            before you close the app.
            """)
        }
    }
}

extension CommunityUploadKind {
    /// What the reviewer's list calls an upload of this kind.
    ///
    /// - Parameter name: The hike's title, or who sent the photographs.
    func reviewTitle(_ name: String) -> String {
        switch self {
        case .route: name
        case .photos where name.isEmpty: String(localized: "Photos for a trail")
        case .photos: String(localized: "Photos from \(name)")
        }
    }
}
