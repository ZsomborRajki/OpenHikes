//
//  ScratchTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Scratch")
struct ScratchTests {
    private static let key = "written"

    /// The folder the sweep is pointed at also holds the app's own settings.
    @Test("the sweep deletes the settings a test made and leaves every other file")
    func sweepLeavesOtherFiles() throws {
        let folder = try Scratch.folder()
        let kept = [
            "com.openhikes.testhost.entitlement.plist",
            "OpenHikesTests-other.plist",
            "OpenHikesTests.plist",
            "tappium.com.OpenHikes.plist",
            "tappium.com.OpenHikesTests.plist",
        ]
        let made = Scratch.settingsPrefix + UUID().uuidString + ".plist"
        for name in kept + [made] {
            try Data().write(to: folder.appending(path: name))
        }

        Scratch.removeSettings(in: folder)

        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(Set(left) == Set(kept))
    }

    @Test("settings are a test's own, and one id gives a second instance over the same values")
    func settingsAreTheirOwn() {
        let id = UUID()
        Scratch.defaults(id).set(true, forKey: Self.key)

        #expect(Scratch.defaults(id).bool(forKey: Self.key))
        #expect(!Scratch.defaults().bool(forKey: Self.key))
        #expect(!UserDefaults.standard.bool(forKey: Self.key))
    }

    @Test("a path has nothing at it, and a folder exists")
    func pathsAndFolders() throws {
        let path = Scratch.path()
        let folder = try Scratch.folder()

        #expect(!FileManager.default.fileExists(atPath: path.path))
        #expect(FileManager.default.fileExists(atPath: folder.path))
        #expect(path.deletingLastPathComponent() == folder.deletingLastPathComponent())
    }
}
