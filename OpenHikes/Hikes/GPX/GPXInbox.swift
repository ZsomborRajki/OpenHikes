//
//  GPXInbox.swift
//  OpenHikes
//
//  Cleanup for the files the system copies into the app rather than opening in
//  place: an AirDrop, a mail attachment, some share extensions. They arrive in
//  `Documents/Inbox`, which nothing else ever empties, so every import that
//  came through it has to remove its own copy.
//

import Foundation

nonisolated enum GPXInbox {
    static var directory: URL? {
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appending(path: "Inbox", directoryHint: .isDirectory)
    }

    /// Whether `url` is a copy the system made, and so the app's to delete. A
    /// file picked in place is the hiker's.
    ///
    /// Compared as resolved paths, because the same directory arrives as `/var`
    /// and as `/private/var`, with and without a trailing slash.
    static func isCopy(_ url: URL, inbox: URL?) -> Bool {
        guard url.isFileURL, let inbox else { return false }
        let parent = url.resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .standardizedFileURL
            .path
        return parent == inbox.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Removes a copy once its import is over and
    /// ``HikeImportOutcome/discardsSourceCopy`` lets it go. Silent about a
    /// failure, which costs only the space.
    @concurrent
    static func discardCopy(at url: URL) async {
        assertOffMainThread(
            "Removing an imported copy touches the file system"
        )
        guard isCopy(url, inbox: directory) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
