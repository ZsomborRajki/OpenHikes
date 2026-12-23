//
//  Scratch.swift
//  OpenHikesTests
//
//  Folders, stores and settings of a test's own.
//

import Foundation
@testable import OpenHikes
import SwiftData

/// Where a test keeps what it writes: everything is under one folder, or one
/// prefix, that the first use of a run empties.
///
/// Nothing is removed *during* a run. SwiftData keeps a store's files open for
/// as long as its container lives, which is longer than a test can see: a
/// `defer` and a `deinit` both run while a context may still hold them, and
/// unlinking them then makes the next save fail. At the first use of a run
/// whatever held them belonged to a process that has since gone. It also
/// leaves a failed test's files to look at.
nonisolated enum Scratch {
    /// What every settings file of a test begins with, and nothing else in the
    /// app's container does: the first use of a run deletes by it.
    static let settingsPrefix = "OpenHikesTests.Scratch-"

    private static let root: URL = {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "OpenHikesTests", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private static let emptiedSettings: Void = removeSettings(
        in: .libraryDirectory.appending(path: "Preferences", directoryHint: .isDirectory)
    )

    /// A path nobody else has, with nothing at it yet.
    static func path() -> URL {
        root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    /// The same, as a folder that exists.
    static func folder() throws -> URL {
        let folder = path()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Both stores in a folder of their own, as the app opens them, with
    /// autosave off.
    @MainActor
    static func container() throws -> ModelContainer {
        let container = try container(in: folder())
        container.mainContext.autosaveEnabled = false
        return container
    }

    /// Both stores in `folder`, opened again if an earlier container left them
    /// there.
    @MainActor
    static func container(in folder: URL) throws -> ModelContainer {
        try ModelContainer.openHikes(
            url: folder.appending(path: "OpenHikes.store"),
            localURL: folder.appending(path: "OpenHikesLocal.store")
        )
    }

    /// Settings nobody else in the process reads. A test that wants a second
    /// instance over the same values asks for both with one `id`.
    static func defaults(_ id: UUID = UUID()) -> UserDefaults {
        _ = emptiedSettings
        guard let defaults = UserDefaults(suiteName: settingsPrefix + id.uuidString) else {
            preconditionFailure("UserDefaults refuses only the app's own identifier and the global domain")
        }
        return defaults
    }

    /// Deletes the settings files in `folder` that a test made, and no other.
    static func removeSettings(in folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(settingsPrefix) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}
