//
//  SharedStoreTests.swift
//  OpenHikesSharedTests
//
//  The App Group contract between OpenHikes and OpenWidgetExtension. Broken,
//  it shows as a blank widget and never as a crash. `SharedStoreFilesTests`
//  takes every kind of file through the faults they share.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Shared store")
struct SharedStoreTests {
    // MARK: Round trips

    @Test("a trail snapshot written by the app is what the widget reads back")
    func trailSnapshotRoundTrip() throws {
        try withSharedStoreSandbox { _ in
            let snapshot = SharedStoreSandbox.trailSnapshot(
                liveFix: SharedTrailSnapshot.LiveFix(
                    coordinate: .init(latitude: 47.702, longitude: 12.853),
                    distanceAlongRouteMeters: 2100,
                    offRouteMeters: 8,
                    timestamp: Date(timeIntervalSince1970: 1_700_001_000),
                    elevationMeters: 730
                )
            )
            SharedStore.save(snapshot)
            #expect(SharedStore.load() == snapshot)
        }
    }

    @Test("a recording snapshot written by the app is what the widget reads back")
    func recordingSnapshotRoundTrip() throws {
        try withSharedStoreSandbox { _ in
            let snapshot = SharedStoreSandbox.recordingSnapshot()
            try SharedStore.saveRecording(snapshot)
            #expect(SharedStore.loadRecording() == snapshot)
        }
    }

    @Test("a basemap set written by the app is what the widget reads back")
    func basemapSetRoundTrip() throws {
        try withSharedStoreSandbox { _ in
            let set = SharedStoreSandbox.basemapSet()
            SharedStore.saveBasemapSet(set)
            #expect(SharedStore.loadBasemapSet(for: set.hikeID) == set)
        }
    }

    /// A widget pinned to one trail keeps its map while another is selected.
    @Test("saving one trail's set leaves another trail's set in place")
    func setsForTwoTrailsCoexist() throws {
        try withSharedStoreSandbox { _ in
            let pinned = SharedStoreSandbox.basemapSet()
            let selected = SharedStoreSandbox.basemapSet()
            SharedStore.saveBasemapSet(pinned)
            SharedStore.saveBasemapSet(selected)

            #expect(SharedStore.loadBasemapSet(for: pinned.hikeID) == pinned)
            #expect(SharedStore.loadBasemapSet(for: selected.hikeID) == selected)
        }
    }

    @Test("an image or a fix queue never written reads as nothing, rather than throwing")
    func loadingBeforeAnySave() throws {
        try withSharedStoreSandbox { _ in
            #expect(SharedStore.basemapImageData(named: "missing.png") == nil)
            let pending = try SharedStore.loadPendingRecordingFixes()
            #expect(pending.isEmpty)
        }
    }

    @Test("bytes that are not JSON at all read as nothing, rather than throwing")
    func loadingGarbageBytes() throws {
        try withSharedStoreSandbox { root in
            let garbage = Data("this is not a snapshot".utf8)
            try garbage.write(to: root.appendingPathComponent(SharedStoreSandbox.trailFileName))
            try garbage.write(to: root.appendingPathComponent(SharedStoreSandbox.recordingFileName))
            let hike = UUID()
            try garbage.write(to: SharedStoreSandbox.basemapSetURL(in: root, for: hike))
            #expect(SharedStore.load() == nil)
            #expect(SharedStore.loadRecording() == nil)
            #expect(SharedStore.loadBasemapSet(for: hike) == nil)
        }
    }

    // MARK: Basemap images

    @Test("a manifest whose images are all on disk is trusted")
    func completeManifestIsTrusted() throws {
        try withSharedStoreSandbox { _ in
            let set = SharedStoreSandbox.basemapSet(fileNames: ["a.png", "b.png"])
            for image in set.images {
                SharedStore.writeBasemapImage(Data("png".utf8), named: image.fileName)
            }

            #expect(SharedStore.hasAllBasemapImages(in: set))
        }
    }

    @Test("a manifest that outlived one of its images is not trusted")
    func manifestMissingAnImageIsNotTrusted() throws {
        try withSharedStoreSandbox { _ in
            let set = SharedStoreSandbox.basemapSet(fileNames: ["a.png", "b.png"])
            SharedStore.writeBasemapImage(Data("png".utf8), named: "a.png")

            #expect(SharedStore.hasAllBasemapImages(in: set) == false)
        }
    }

    /// Trusted, a render that produced nothing would never be tried again.
    @Test("a manifest advertising no images at all is not trusted")
    func emptyManifestIsNotTrusted() throws {
        try withSharedStoreSandbox { _ in
            #expect(SharedStore.hasAllBasemapImages(in: SharedStoreSandbox.basemapSet(fileNames: [])) == false)
        }
    }

    @Test("the first image write creates the directory it needs")
    func firstWriteCreatesTheDirectory() throws {
        try withSharedStoreSandbox { root in
            let directory = root.appendingPathComponent(
                SharedStoreSandbox.basemapDirectoryName,
                isDirectory: true
            )
            try #require(!FileManager.default.fileExists(atPath: directory.path))

            #expect(SharedStore.writeBasemapImage(Data("png".utf8), named: "a.png"))
            #expect(SharedStore.basemapImageData(named: "a.png") == Data("png".utf8))
        }
    }

    // MARK: Two processes

    /// What `SharedStoreFilesTests.everyWriteIsAtomic` proves by the file's
    /// number, watched from the reader's side. Every write shrinks or grows the
    /// file, which is when one in place tears worst.
    ///
    /// The loops are bounded because neither side suspends: a reader spinning
    /// until the writer is done would never let it run on a single core.
    @Test("a reader beside a writer never sees a mix of old and new bytes")
    func concurrentReaderSeesWholeSnapshots() async throws {
        try await withSharedStoreSandbox { root in
            let url = root.appendingPathComponent(SharedStoreSandbox.trailFileName)
            let big = SharedStoreSandbox.trailSnapshot(title: "Big", pointCount: 4000)
            let small = SharedStoreSandbox.trailSnapshot(title: "Small", pointCount: 2)
            SharedStore.save(big)

            async let writes: Int = {
                for index in 0 ..< 400 { SharedStore.save(index.isMultiple(of: 2) ? small : big) }
                return 400
            }()
            async let observations: [String?] = {
                (0 ..< 600).map { _ in SharedStore.load()?.title }
            }()

            let (written, seen) = await (writes, observations)
            #expect(written == 400)
            #expect(seen.count == 600)
            #expect(seen.allSatisfy { $0 == "Big" || $0 == "Small" })

            // A torn file has to fail the check above, or passing it says
            // nothing.
            let encoded = try JSONEncoder().encode(big)
            try Data(encoded.prefix(encoded.count / 2)).write(to: url)
            #expect(SharedStore.load()?.title == nil)
        }
    }

    // MARK: No container

    @Test("with no container the recording APIs say so rather than losing a fix silently")
    func noContainerThrowsFromTheRecordingAPIs() {
        withoutSharedStoreContainer {
            expectContainerUnavailable { try SharedStore.saveRecording(SharedStoreSandbox.recordingSnapshot()) }
            expectContainerUnavailable { try SharedStore.clearRecording() }
            expectContainerUnavailable { try SharedStore.appendPendingRecordingFix(.sample()) }
            expectContainerUnavailable { try SharedStore.loadPendingRecordingFixes() }
            expectContainerUnavailable { try SharedStore.removePendingRecordingFixes(ids: []) }
            expectContainerUnavailable {
                try SharedStore.claimRecordingWidgetSample(sessionID: UUID(), minimumInterval: 30)
            }
            expectContainerUnavailable { try SharedStore.clearPendingRecordingFixes() }
        }
    }
}

/// `SharedRecordingStoreError` is not `Equatable`, so the case has to be
/// matched by hand rather than passed to `#expect(throws:)` as a value.
private func expectContainerUnavailable(
    sourceLocation: SourceLocation = #_sourceLocation,
    _ body: () throws -> some Any
) {
    #expect(sourceLocation: sourceLocation) {
        _ = try body()
    } throws: { error in
        guard case SharedRecordingStoreError.containerUnavailable = error else { return false }
        return true
    }
}
