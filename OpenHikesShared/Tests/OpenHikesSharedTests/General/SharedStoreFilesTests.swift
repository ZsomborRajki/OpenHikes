//
//  SharedStoreFilesTests.swift
//  OpenHikesSharedTests
//
//  What `SharedStore` does with each kind of file it keeps, held case by case:
//  where the file is, and what comes back when there is no container, no file,
//  or a file that cannot be used. The app and the widget are updated together
//  but the files outlive both, so a path or an answer that moves is a widget
//  that goes blank on an installed build.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Shared store files")
struct SharedStoreFilesTests {
    /// Each kind of JSON file, with the calls that write, read and remove it.
    enum Kind: CaseIterable, Sendable {
        case selectedTrail, pinnedTrail, recording, weather, catalog, basemapSet

        static let hikeID = UUID()
        static let versioned: [Self] = [.selectedTrail, .pinnedTrail, .recording, .weather]
        static let filedByHike: [Self] = [.pinnedTrail, .basemapSet]

        var path: String {
            switch self {
            case .selectedTrail: "trail-snapshot.json"
            case .pinnedTrail: "trail-snapshots/\(Self.hikeID.uuidString).json"
            case .recording: "recording-snapshot.json"
            case .weather: "weather-reading.json"
            case .catalog: "hike-catalogue.json"
            case .basemapSet: "basemap-sets/\(Self.hikeID.uuidString).json"
            }
        }

        /// Keys the payload cannot be read without.
        var requiredKeys: [String] {
            switch self {
            case .selectedTrail, .pinnedTrail: ["hikeID", "title", "tintHex", "totalDistanceMeters"]
            case .recording: ["sessionID"]
            case .weather: ["temperatureCelsius"]
            case .catalog: ["hikes"]
            case .basemapSet: ["hikeID", "coverage"]
            }
        }

        var fileName: String { URL(filePath: path).lastPathComponent }

        func url(in root: URL) -> URL { root.appending(path: path) }

        func save() throws {
            switch self {
            case .selectedTrail:
                SharedStore.save(SharedStoreSandbox.trailSnapshot(hikeID: Self.hikeID))
            case .pinnedTrail:
                SharedStore.saveTrailSnapshot(SharedStoreSandbox.trailSnapshot(hikeID: Self.hikeID))
            case .recording:
                try SharedStore.saveRecording(SharedStoreSandbox.recordingSnapshot())
            case .weather:
                SharedStore.saveWeatherReading(try Self.reading())
            case .catalog:
                SharedStore.saveHikeCatalog(SharedHikeCatalog(hikes: [
                    SharedHikeSummary(id: Self.hikeID, name: "Thumsee Loop", date: .distantPast, distanceMeters: 1),
                ]))
            case .basemapSet:
                SharedStore.saveBasemapSet(SharedStoreSandbox.basemapSet(hikeID: Self.hikeID))
            }
        }

        /// Whether the store hands anything back for this kind.
        func loads(for hikeID: UUID = Self.hikeID) -> Bool {
            switch self {
            case .selectedTrail: SharedStore.load() != nil
            case .pinnedTrail: SharedStore.loadTrailSnapshot(for: hikeID) != nil
            case .recording: SharedStore.loadRecording() != nil
            case .weather: SharedStore.loadWeatherReading() != nil
            case .catalog: !SharedStore.loadHikeCatalog().hikes.isEmpty
            case .basemapSet: SharedStore.loadBasemapSet(for: hikeID) != nil
            }
        }

        private static func reading() throws -> SharedWeatherReading {
            try #require(
                SharedWeatherReading(temperatureCelsius: 12, capturedAt: .distantPast, subject: .hiker)
            )
        }
    }

    // MARK: Where the files are

    @Test("each kind is written where an installed build reads it, and read back", arguments: Kind.allCases)
    func pathsAreStable(kind: Kind) throws {
        try withSharedStoreSandbox { root in
            try kind.save()

            let (loaded, diagnostics) = withSharedStoreDiagnostics { kind.loads() }
            #expect(loaded)
            #expect(diagnostics.isEmpty)
            // The selected trail is filed under its hike as well, and a
            // recording is written under the fix queue's lock.
            var expected: Set = [kind.path]
            if kind == .selectedTrail { expected.insert(Kind.pinnedTrail.path) }
            if kind == .recording { expected.insert("pending-fixes.lock") }
            #expect(try files(in: root) == expected)
        }
    }

    @Test("a hike has a snapshot from the write that files it to the clear that removes it")
    func hasTrailSnapshotFollowsTheFile() throws {
        try withSharedStoreSandbox { _ in
            #expect(!SharedStore.hasTrailSnapshot(for: Kind.hikeID))
            try Kind.pinnedTrail.save()
            #expect(SharedStore.hasTrailSnapshot(for: Kind.hikeID))
            #expect(!SharedStore.hasTrailSnapshot(for: UUID()))
            SharedStore.clearTrailSnapshot(for: Kind.hikeID)
            #expect(!SharedStore.hasTrailSnapshot(for: Kind.hikeID))
        }
    }

    @Test("replacing a file swaps it rather than rewriting it in place", arguments: Kind.allCases)
    func everyWriteIsAtomic(kind: Kind) throws {
        try withSharedStoreSandbox { root in
            try kind.save()
            try edit(kind, in: root) { $0["stale"] = true }
            let url = kind.url(in: root)
            // Held open, so the replacement cannot be given the same number.
            let held = try FileHandle(forReadingFrom: url)
            defer { try? held.close() }
            let before = try fileNumber(of: url)

            try kind.save()

            #expect(try fileNumber(of: url) != before)
            #expect(try SharedStoreSandbox.readObject(at: url)["stale"] == nil)
        }
    }

    /// The longest write in the container. Half an image is drawn as a broken
    /// map, where a missing one leaves the line alone.
    @Test("rewriting a basemap image swaps the file rather than rewriting it in place")
    func basemapImageWriteReplacesTheFile() throws {
        try withSharedStoreSandbox { root in
            let url = root.appending(path: SharedStoreSandbox.basemapDirectoryName).appending(path: "a.png")
            #expect(SharedStore.writeBasemapImage(Data(repeating: 0xAB, count: 64_000), named: "a.png"))
            let held = try FileHandle(forReadingFrom: url)
            defer { try? held.close() }
            let before = try fileNumber(of: url)

            #expect(SharedStore.writeBasemapImage(Data(repeating: 0xCD, count: 32), named: "a.png"))

            #expect(try fileNumber(of: url) != before)
            #expect(SharedStore.basemapImageData(named: "a.png")?.count == 32)
        }
    }

    @Test("a payload that cannot be encoded writes nothing and makes no folder")
    func unencodablePayloadWritesNothing() throws {
        try withSharedStoreSandbox { root in
            var snapshot = SharedStoreSandbox.trailSnapshot()
            snapshot.totalDistanceMeters = .nan

            let (_, diagnostics) = withSharedStoreDiagnostics { SharedStore.save(snapshot) }

            #expect(diagnostics.isEmpty)
            let entries = try entries(in: root)
            #expect(entries.isEmpty)
        }
    }

    @Test("a file at the container's root is written with no folder made for it", arguments: [Kind.weather, .catalog])
    func rootFileMakesNoFolder(kind: Kind) throws {
        try withSharedStoreSandbox { root in
            try kind.save()
            let entries = try entries(in: root)
            #expect(entries == [kind.path])

            try FileManager.default.removeItem(at: root)
            try kind.save()
            #expect(!FileManager.default.fileExists(atPath: root.path))
        }
    }

    // MARK: Files that cannot be used

    @Test("a missing file reads as nothing, is not reported and leaves nothing behind", arguments: Kind.allCases)
    func missingFile(kind: Kind) throws {
        try withSharedStoreSandbox { root in
            let (loaded, diagnostics) = withSharedStoreDiagnostics { kind.loads() }

            #expect(!loaded)
            #expect(diagnostics.isEmpty)
            let entries = try entries(in: root)
            #expect(entries.isEmpty)
        }
    }

    @Test("a file that cannot be decoded is reported once, by name and key, and kept", arguments: Kind.allCases)
    func undecodableFile(kind: Kind) throws {
        try withSharedStoreSandbox { root in
            for key in kind.requiredKeys {
                try kind.save()
                try edit(kind, in: root) { $0.removeValue(forKey: key) }
                let before = try Data(contentsOf: kind.url(in: root))

                let (loaded, diagnostics) = withSharedStoreDiagnostics { kind.loads() }

                #expect(!loaded, "\(key)")
                #expect(diagnostics == [
                    .decodeFailed(file: kind.fileName, detail: "missing key '\(key)' at root"),
                ])
                #expect(try Data(contentsOf: kind.url(in: root)) == before)
            }
        }
    }

    @Test("bytes that cannot be read off the disk read as nothing and are not reported", arguments: Kind.allCases)
    func unreadableFile(kind: Kind) throws {
        try withSharedStoreSandbox { root in
            try FileManager.default.createDirectory(at: kind.url(in: root), withIntermediateDirectories: true)

            let (loaded, diagnostics) = withSharedStoreDiagnostics { kind.loads() }

            #expect(!loaded)
            #expect(diagnostics.isEmpty)
        }
    }

    @Test("a versioned file of another version is refused, reported once and kept", arguments: Kind.versioned, [0, 2])
    func otherVersion(kind: Kind, version: Int) throws {
        try withSharedStoreSandbox { root in
            try kind.save()
            try edit(kind, in: root) { $0["schemaVersion"] = version }
            let before = try Data(contentsOf: kind.url(in: root))

            let (loaded, diagnostics) = withSharedStoreDiagnostics { kind.loads() }

            #expect(!loaded)
            #expect(diagnostics == [
                .unsupportedSchemaVersion(file: kind.fileName, found: version, supported: 1),
            ])
            #expect(try Data(contentsOf: kind.url(in: root)) == before)
        }
    }

    @Test("the catalog and a basemap set carry no version and obey none", arguments: [Kind.catalog, .basemapSet])
    func unversionedFile(kind: Kind) throws {
        try withSharedStoreSandbox { root in
            try kind.save()
            try edit(kind, in: root) { object in
                #expect(object["schemaVersion"] == nil)
                object["schemaVersion"] = 99
            }

            let (loaded, diagnostics) = withSharedStoreDiagnostics { kind.loads() }

            #expect(loaded)
            #expect(diagnostics.isEmpty)
        }
    }

    @Test("a file that names another hike is not handed back, reported or removed", arguments: Kind.filedByHike)
    func misfiledFile(kind: Kind) throws {
        try withSharedStoreSandbox { root in
            try kind.save()
            let other = UUID()
            let misfiled = kind.url(in: root).deletingLastPathComponent().appending(path: "\(other.uuidString).json")
            try FileManager.default.copyItem(at: kind.url(in: root), to: misfiled)

            let (loaded, diagnostics) = withSharedStoreDiagnostics { kind.loads(for: other) }

            #expect(!loaded)
            #expect(diagnostics.isEmpty)
            #expect(FileManager.default.fileExists(atPath: misfiled.path))
        }
    }

    // MARK: No container

    @Test("with no container nothing is read, written, removed or reported")
    func noContainer() {
        let (_, diagnostics) = withSharedStoreDiagnostics {
            withoutSharedStoreContainer {
                for kind in Kind.allCases {
                    if kind != .recording { #expect(throws: Never.self) { try kind.save() } }
                    #expect(!kind.loads())
                }
                #expect(SharedStore.basemapImageData(named: "a.png") == nil)
                #expect(!SharedStore.hasAllBasemapImages(in: SharedStoreSandbox.basemapSet()))
                #expect(!SharedStore.writeBasemapImage(Data("png".utf8), named: "a.png"))
                SharedStore.clear()
                SharedStore.clearTrailSnapshot(for: Kind.hikeID)
                SharedStore.clearWeatherReading()
                SharedStore.clearBasemaps(for: Kind.hikeID)
                SharedStore.clearBasemaps()
                SharedStore.pruneTrailSnapshots(keeping: [])
                SharedStore.pruneBasemaps(keeping: [])
                SharedStore.pruneBasemapImages(supersededBy: SharedStoreSandbox.basemapSet())
                SharedStore.removeBasemapImages(named: ["a.png"])
            }
        }
        #expect(diagnostics.isEmpty)
    }

    // MARK: Removing one

    @Test("each clear removes its own file and no other")
    func clearsRemoveTheirOwn() throws {
        let clears: [(Kind, () throws -> Void)] = [
            (.selectedTrail, { SharedStore.clear() }),
            (.pinnedTrail, { SharedStore.clearTrailSnapshot(for: Kind.hikeID) }),
            (.recording, { try SharedStore.clearRecording() }),
            (.weather, { SharedStore.clearWeatherReading() }),
            (.basemapSet, { SharedStore.clearBasemaps(for: Kind.hikeID) }),
        ]
        for (kind, clear) in clears {
            try withSharedStoreSandbox { root in
                for each in Kind.allCases { try each.save() }
                for image in SharedStoreSandbox.basemapSet().images {
                    SharedStore.writeBasemapImage(Data("png".utf8), named: image.fileName)
                }
                let before = try contents(in: root)

                try clear()

                #expect(try contents(in: root) == before.filter { $0.key != kind.path }, "\(kind)")
            }
        }
    }

    // MARK: Helpers

    /// Every file under `root`, by its path from there.
    private func files(in root: URL) throws -> Set<String> {
        Set(try FileManager.default.subpathsOfDirectory(atPath: root.path).filter { path in
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: root.appending(path: path).path, isDirectory: &isDirectory)
            return !isDirectory.boolValue
        })
    }

    private func contents(in root: URL) throws -> [String: Data] {
        let paths = try files(in: root)
        return try Dictionary(uniqueKeysWithValues: paths.map { ($0, try Data(contentsOf: root.appending(path: $0))) })
    }

    /// What stands directly in `root`, an empty folder included.
    private func entries(in root: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.path)
    }

    private func edit(_ kind: Kind, in root: URL, _ change: (inout [String: Any]) -> Void) throws {
        var object = try SharedStoreSandbox.readObject(at: kind.url(in: root))
        change(&object)
        try SharedStoreSandbox.write(object, to: kind.url(in: root))
    }

    private func fileNumber(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try #require(attributes[.systemFileNumber] as? Int)
    }
}
