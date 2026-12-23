//
//  SharedStorePruneTests.swift
//  OpenHikesSharedTests
//
//  The calls that delete by listing a folder. Each keeps by name, so what
//  matters beside the files it was meant for is what it does with a name it
//  does not know, and with a folder that is not there.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Shared store prunes")
struct SharedStorePruneTests {
    private static let kept = UUID()
    private static let dropped = UUID()

    /// Files no build writes into a folder of files named for hikes. The last
    /// is a kept hike's in another case, which the store never reads by name.
    private static let unexpected = [
        ".hidden", "stray.json", "notes.txt", "\(kept.uuidString)", "\(kept.uuidString).json.bak",
        "\(kept.uuidString.lowercased())-copy.json",
    ]

    enum Folder: String, CaseIterable, Sendable {
        case trails = "trail-snapshots"
        case basemapSets = "basemap-sets"

        func prune(keeping hikeIDs: Set<UUID>) {
            switch self {
            case .trails: SharedStore.pruneTrailSnapshots(keeping: hikeIDs)
            case .basemapSets: SharedStore.pruneBasemaps(keeping: hikeIDs)
            }
        }
    }

    @Test("a prune by hike keeps the kept hikes' files and takes every other name", arguments: Folder.allCases)
    func pruneKeepsByHike(folder: Folder) throws {
        try withSharedStoreSandbox { root in
            let keptFile = "\(Self.kept.uuidString).json"
            let names = [keptFile, "\(Self.dropped.uuidString).json"] + Self.unexpected
            try fill(folder.rawValue, with: names, in: root)
            try fill("\(folder.rawValue)/nested", with: ["inside.json"], in: root)
            let outside = try fillOutside(folder.rawValue, in: root)

            folder.prune(keeping: [Self.kept, UUID()])

            #expect(try contents(of: folder.rawValue, in: root) == [keptFile])
            #expect(outside.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        }
    }

    @Test("a prune with nothing to keep empties the folder and leaves it there", arguments: Folder.allCases)
    func pruneKeepingNothing(folder: Folder) throws {
        try withSharedStoreSandbox { root in
            try fill(folder.rawValue, with: ["\(Self.kept.uuidString).json"] + Self.unexpected, in: root)
            let outside = try fillOutside(folder.rawValue, in: root)

            folder.prune(keeping: [])

            #expect(try contents(of: folder.rawValue, in: root).isEmpty)
            #expect(outside.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        }
    }

    @Test("with no folders, no prune or removal makes one or touches another file")
    func missingFolders() throws {
        try withSharedStoreSandbox { root in
            try Data("{}".utf8).write(to: root.appending(path: "trail-snapshot.json"))

            for keeping in [[], [Self.kept]] as [Set<UUID>] {
                SharedStore.pruneTrailSnapshots(keeping: keeping)
                SharedStore.pruneBasemaps(keeping: keeping)
            }
            SharedStore.pruneBasemapImages(supersededBy: SharedStoreSandbox.basemapSet())
            SharedStore.clearTrailSnapshot(for: Self.kept)
            SharedStore.clearBasemaps(for: Self.kept)
            SharedStore.removeBasemapImages(named: ["a.png"])
            SharedStore.clearBasemaps()

            #expect(try contents(of: "", in: root) == ["trail-snapshot.json"])
        }
    }

    // MARK: Images

    /// An image is its trail's by the id its name starts with, in either case
    /// and whatever follows, unlike a manifest, which has one name.
    private static let keptImages = [
        "\(kept.uuidString)-square-light.jpg", "\(kept.uuidString.lowercased())-half-written", kept.uuidString,
    ]
    private static let droppedImages = ["\(dropped.uuidString)-square-light.jpg", "\(dropped.uuidString)-wide.jpg"]
    private static let unownedImages = [
        ".hidden", "stray.png", String(kept.uuidString.dropLast()), "x\(kept.uuidString).jpg",
    ]
    private static let allImages = keptImages + droppedImages + unownedImages

    @Test("pruning basemaps keeps every image of a kept trail and takes the rest")
    func pruneBasemapsByOwner() throws {
        try withSharedStoreSandbox { root in
            try fill("basemaps", with: Self.allImages, in: root)

            SharedStore.pruneBasemaps(keeping: [Self.kept])
            #expect(try contents(of: "basemaps", in: root) == Set(Self.keptImages))

            SharedStore.pruneBasemaps(keeping: [])
            #expect(try contents(of: "basemaps", in: root).isEmpty)
        }
    }

    @Test("a re-render takes only its own trail's superseded images")
    func pruneSupersededImages() throws {
        try withSharedStoreSandbox { root in
            try fill("basemaps", with: Self.allImages, in: root)
            let named = Self.droppedImages[0]

            SharedStore.pruneBasemapImages(
                supersededBy: SharedStoreSandbox.basemapSet(hikeID: Self.dropped, fileNames: [named])
            )

            #expect(
                try contents(of: "basemaps", in: root)
                    == Set(Self.keptImages + Self.unownedImages + [named])
            )
        }
    }

    @Test("clearing one trail's basemaps takes its manifest and images and nothing unowned")
    func clearOneTrail() throws {
        try withSharedStoreSandbox { root in
            let manifests = [Self.kept, Self.dropped].map { "\($0.uuidString).json" }
            try fill("basemaps", with: Self.allImages, in: root)
            try fill("basemap-sets", with: manifests + ["stray.json"], in: root)
            try fill("trail-snapshots", with: manifests, in: root)

            SharedStore.clearBasemaps(for: Self.dropped)

            #expect(try contents(of: "basemaps", in: root) == Set(Self.keptImages + Self.unownedImages))
            #expect(try contents(of: "basemap-sets", in: root) == [manifests[0], "stray.json"])
            #expect(try contents(of: "trail-snapshots", in: root) == Set(manifests))
        }
    }

    @Test("removing images by name takes exactly those names")
    func removeByName() throws {
        try withSharedStoreSandbox { root in
            try fill("basemaps", with: Self.allImages, in: root)

            SharedStore.removeBasemapImages(named: [])
            #expect(try contents(of: "basemaps", in: root) == Set(Self.allImages))

            let named: Set = ["stray.png", Self.droppedImages[0]]
            SharedStore.removeBasemapImages(named: named.union(["never-written.png"]))
            #expect(try contents(of: "basemaps", in: root) == Set(Self.allImages).subtracting(named))
        }
    }

    @Test("clearing every basemap takes both folders and nothing else")
    func clearEveryBasemap() throws {
        try withSharedStoreSandbox { root in
            for folder in ["basemaps", "basemap-sets", "trail-snapshots"] {
                try fill(folder, with: ["stray"], in: root)
            }

            SharedStore.clearBasemaps()

            #expect(try contents(of: "", in: root) == ["trail-snapshots"])
        }
    }

    // MARK: Helpers

    private func fill(_ folder: String, with names: [String], in root: URL) throws {
        let directory = root.appending(path: folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in names { try Data("x".utf8).write(to: directory.appending(path: name)) }
    }

    /// A file at the root and one in every other folder of hikes' files, which
    /// a prune of `folder` has no say over.
    private func fillOutside(_ folder: String, in root: URL) throws -> [URL] {
        let folders = Folder.allCases.map(\.rawValue).filter { $0 != folder } + [""]
        return try folders.map { other in
            try fill(other, with: ["outside.json"], in: root)
            return root.appending(path: other).appending(path: "outside.json")
        }
    }

    private func contents(of folder: String, in root: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: folder).path))
    }
}
