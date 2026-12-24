//
//  StagedFilesTests.swift
//  OpenHikesTests
//
//  The directory a share writes into, and the launch sweep the Commons
//  photographs' two controllers share: what each removes, and what it has to
//  leave alone.
//
//  Each controller's own suite holds it to its own parent and its own kept
//  directory. What neither can show is the keeping itself, because there the
//  sweep usually lists the parent before the first search has written
//  anything. Here the kept directory is full before the sweep starts.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Staged files")
struct StagedFilesTests {
    private static func directory(holdingAFileIn parent: URL) throws -> URL {
        let directory = StagedFiles.freshDirectory(in: parent)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("staged".utf8).write(to: directory.appendingPathComponent("photo.jpeg"))
        return directory
    }

    @Test("a fresh directory is inside its parent, new every time, and not yet made")
    func freshDirectoriesAreNamedOnly() {
        let parent = Scratch.path()

        let first = StagedFiles.freshDirectory(in: parent)
        let second = StagedFiles.freshDirectory(in: parent)

        #expect(first.deletingLastPathComponent().standardizedFileURL == parent.standardizedFileURL)
        #expect(first != second)
        #expect(!FileManager.default.fileExists(atPath: first.path))
    }

    /// Shared 61 and 59 minutes ago, and dated after the file is in: writing it
    /// dates the directory.
    @Test("a share gets an empty directory, and clears only what was shared too long ago to be read still")
    func shareClearsWhatEarlierSharesLeft() throws {
        let files = FileManager.default
        let parent = Scratch.path()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let stale = try Self.directory(holdingAFileIn: parent)
        let recent = try Self.directory(holdingAFileIn: parent)
        try files.setAttributes([.modificationDate: now - 61 * 60], ofItemAtPath: stale.path)
        try files.setAttributes([.modificationDate: now - 59 * 60], ofItemAtPath: recent.path)

        let shared = try StagedFiles.shareDirectory(in: parent, now: now)

        #expect(StagedFiles.shareParent.lastPathComponent == "GPXExports")
        #expect(shared.deletingLastPathComponent().standardizedFileURL == parent.standardizedFileURL)
        #expect(try files.contentsOfDirectory(atPath: shared.path).isEmpty)
        #expect(!files.fileExists(atPath: stale.path))
        #expect(files.fileExists(atPath: recent.appendingPathComponent("photo.jpeg").path))
    }

    /// The sweep runs off the main actor, so a search can be writing into the
    /// current directory by the time it lists the parent. Waited out whole:
    /// the current directory can be the last one it reaches.
    @Test("a sweep removes everything an earlier launch left, and keeps the current directory")
    func sweepKeepsTheCurrentDirectory() async throws {
        let parent = Scratch.path()
        let earlier = try Self.directory(holdingAFileIn: parent)
        let alsoEarlier = try Self.directory(holdingAFileIn: parent)
        let current = try Self.directory(holdingAFileIn: parent)

        await StagedFiles.sweep(parent, keeping: current).value

        #expect(!FileManager.default.fileExists(atPath: earlier.path))
        #expect(!FileManager.default.fileExists(atPath: alsoEarlier.path))
        #expect(FileManager.default.fileExists(atPath: current.appendingPathComponent("photo.jpeg").path))
    }

    @Test("a sweep of a parent no launch has made yet is not an error")
    func sweepOfAMissingParent() async {
        let parent = Scratch.path()

        await StagedFiles.sweep(parent, keeping: StagedFiles.freshDirectory(in: parent)).value

        #expect(!FileManager.default.fileExists(atPath: parent.path))
    }

    @Test("removing a directory takes what is in it")
    func removeTakesTheContents() async throws {
        let parent = Scratch.path()
        let directory = try Self.directory(holdingAFileIn: parent)

        await StagedFiles.remove(directory).value

        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
}
