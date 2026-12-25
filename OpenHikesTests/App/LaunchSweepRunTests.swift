//
//  LaunchSweepRunTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import SwiftData
import SwiftUI
import Testing

/// Which launches run the sweeps, over real files that no hike claims and that
/// one sweep takes. What a sweep may take is `LaunchSweepFailureTests`' and
/// `LaunchPhotoReclaimFailureTests`' subject.
@Suite("When the launch sweeps run")
struct LaunchSweepRunTests {
    private static let tileKey = "osm/14/8723/5685@2.0"

    /// A saved tile and a photo file. Every one looks like these two on the
    /// in-memory fallback, whose library is empty.
    private struct UnclaimedFiles {
        let tiles = TileSandbox()
        let photos = HikePhotoStore(storageRoot: Scratch.path())
        private let photo = "\(UUID().uuidString).jpg"

        var swept: LaunchSweepFiles {
            let localStates = UnclaimedWait(file: Scratch.path())
            return LaunchSweepFiles(tiles: tiles.cache, photos: photos, localStates: localStates, tileLimit: 1)
        }
        var tileIsThere: Bool { tiles.isSaved(LaunchSweepRunTests.tileKey) }
        var photoIsThere: Bool { FileManager.default.fileExists(atPath: photoFile.path) }
        private var photoFile: URL { photos.directory.appending(path: photo) }

        /// Puts both files down, the photo with all of its ``UnclaimedWait``
        /// behind it but the last step.
        func place() async throws {
            try tiles.save(key: LaunchSweepRunTests.tileKey)
            try FileManager.default.createDirectory(at: photos.directory, withIntermediateDirectories: true)
            try Data("photo bytes".utf8).write(to: photoFile)
            for launch in UnclaimedWait.launchesUntilOver(from: .now - 2 * UnclaimedWait.beforeDeleting).dropLast() {
                await offMain { [photos] in _ = photos.reclaimOrphans(claimedBy: [], now: launch) }
            }
            try #require(tileIsThere && photoIsThere)
        }
    }

    /// One appearance of the map, and whatever it set going finished: the photo
    /// sweep by its task, the tile trim by the serial queue it is on.
    ///
    /// - Returns: whether there was a photo sweep, which only a refused run
    ///   goes without here: this library can always be read.
    private func appear(_ model: OpenHikesModel, over files: UnclaimedFiles) async -> Bool {
        let sweep = model.runLaunchSweeps(in: model.container.mainContext, files: files.swept)
        await sweep?.value
        await TileCache.performMaintenance { /* Behind the trim, if there was one. */ }
        return sweep != nil
    }

    @Test("a launch on temporary storage sweeps nothing, the alert dismissed or not")
    func temporaryStorageSweepsNothing() async throws {
        let files = UnclaimedFiles()
        try await files.place()
        let fallback = try StartupModelProbe(startupIssue: StorageStartupIssue(underlyingDescription: "corrupt"))

        #expect(await !appear(fallback.model, over: files))
        fallback.model.showingStorageStartupIssue.wrappedValue = false
        try #require(fallback.model.startupIssue == nil, "the hiker has tapped OK")
        #expect(await !appear(fallback.model, over: files))

        #expect(files.tileIsThere, "every map saved for a walk with no signal is one of these")
        #expect(files.photoIsThere, "and every photo, whose pixels exist nowhere else")

        // The control: at that moment a launch on the real store takes both.
        let healthy = try StartupModelProbe(startupIssue: nil)
        #expect(await appear(healthy.model, over: files))
        #expect(!files.tileIsThere)
        #expect(!files.photoIsThere)
    }

    @Test("a map that appears again in the same launch sweeps nothing twice")
    func secondAppearanceSweepsNothing() async throws {
        let files = UnclaimedFiles()
        try await files.place()
        let probe = try StartupModelProbe(startupIssue: nil)
        #expect(await appear(probe.model, over: files))
        #expect(!files.tileIsThere)
        #expect(!files.photoIsThere)

        try await files.place()
        #expect(await !appear(probe.model, over: files))

        #expect(files.tileIsThere)
        #expect(files.photoIsThere)
    }

    /// The default is what the map's `onAppear` passes.
    @Test("a launch under test has no files to sweep")
    func hostedLaunchHasNoFiles() {
        #expect(LaunchSweepFiles.forThisLaunch() == nil)
    }
}
