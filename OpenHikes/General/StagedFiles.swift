//
//  StagedFiles.swift
//  OpenHikes
//
//  The directory a share writes into, the sweeps that clear up a staging
//  directory in `tmp` nobody came back for, and the deletion of one its owner
//  lets go of. Every owner but a share removes its own files, but on a path
//  that never runs when the system kills the app in the background.
//
//  What another launch may still be reading is swept by age
//  (``purge(in:before:)``). What no later launch can want is swept whole, but
//  for the directory this launch is using (``sweep(_:keeping:)``).
//
//  A failure to remove something is silent, because it is housekeeping and must
//  not fail a share or blank a preview.
//

import Foundation

nonisolated enum StagedFiles {
    /// How long a file staged for the share sheet is left alone before a later
    /// share removes it. The sheet copies it within seconds, so this is slack
    /// for a slow destination.
    static let shareLifetime: TimeInterval = 3600

    /// Where a share writes what it hands over: a directory of the app's own,
    /// so that ``purge(in:before:)`` sweeps nothing else out of `tmp`. The
    /// name is the one earlier builds gave it, so what they left goes too.
    static var shareParent: URL {
        FileManager.default.temporaryDirectory
            .appending(path: "GPXExports", directoryHint: .isDirectory)
    }

    /// An empty directory for one share to write into, made once whatever
    /// earlier shares left there for longer than ``shareLifetime`` is gone.
    /// Only a suite names another `parent` or `now`.
    static func shareDirectory(in parent: URL = shareParent, now: Date = .now) throws -> URL {
        purge(in: parent, before: now - shareLifetime)
        let directory = freshDirectory(in: parent)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Removes everything in `parent` last written before `cutoff`.
    ///
    /// An entry is judged by when it was last written, never by whether
    /// anything still holds it, so the caller's lifetime has to outlast its
    /// own slowest piece of work.
    static func purge(in parent: URL, before cutoff: Date) {
        let manager = FileManager.default
        let staged = (try? manager.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for url in staged {
            let modified = try? url
                .resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate
            guard let modified, modified < cutoff else { continue }
            try? manager.removeItem(at: url)
        }
    }

    /// A directory inside `parent` that nothing else will be handed, named but
    /// not created.
    static func freshDirectory(in parent: URL) -> URL {
        parent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    /// Removes whatever an earlier launch left in `parent`, except `current`,
    /// the entry of `parent` this launch has already handed out. It is spared
    /// by its name, so a directory further down would go with the entry above
    /// it.
    ///
    /// Answers the sweep, for a suite to wait out.
    @discardableResult static func sweep(_ parent: URL, keeping current: URL) -> Task<Void, Never> {
        let kept = current.lastPathComponent
        return Task.detached(priority: .utility) {
            let manager = FileManager.default
            let left = (try? manager.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
            for url in left where url.lastPathComponent != kept {
                try? manager.removeItem(at: url)
            }
        }
    }

    /// Removes `url` and everything in it, off the main actor. What a kill
    /// leaves behind goes with the next sweep of its parent. Answers the
    /// deletion, for a suite to wait out.
    @discardableResult static func remove(_ url: URL) -> Task<Void, Never> {
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
