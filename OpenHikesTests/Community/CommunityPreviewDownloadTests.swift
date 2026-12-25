//
//  CommunityPreviewDownloadTests.swift
//  OpenHikesTests
//
//  When a preview's downloads may be deleted, and whose. Deleted while the
//  import still reads them, the saved hike loses its photographs. Deleted while
//  the download still writes, the directory is made again and nothing collects
//  it.
//
//  The order is asserted and not only the result, because a discard that did
//  not wait leaves no directory either, on a good day.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Synchronization
import Testing

@MainActor
@Suite("Community preview downloads")
struct CommunityPreviewDownloadTests {
    private func downloadDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommunityHikeTest-\(UUID().uuidString)", isDirectory: true)
        try photograph(in: directory)
        return directory
    }

    /// Puts a photograph in a preview's directory, for a test to ask after: a
    /// discard that takes the wrong directory takes what is in it.
    @discardableResult private func photograph(in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let photo = directory.appendingPathComponent("photo-0.jpeg")
        try Data("photo".utf8).write(to: photo)
        return photo
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// For a test that asserts a directory survived. Nothing else deletes it.
    private func remove(_ directories: URL...) {
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// The discard is a detached task that nothing hands back.
    private func settleRemoval(of directory: URL) async {
        await settleDelegateHop(until: "the download directory to be deleted") {
            !exists(directory)
        }
    }

    @Test("a download still running holds the directory open")
    func anUnfinishedDownloadDelaysTheRemoval() async throws {
        let directory = try downloadDirectory()
        let gate = TestGate()
        let download = Task { await gate.wait() }

        CommunityHikeView.discardDownloads(at: directory, after: [download, nil])

        await settleDelegateHop(until: "the discard to have had a chance to run")
        #expect(exists(directory), "the directory went while a download was still writing into it")

        gate.open()
        await settleRemoval(of: directory)
        #expect(!exists(directory))
    }

    @Test("an import still running holds the directory open")
    func anUnfinishedImportDelaysTheRemoval() async throws {
        let directory = try downloadDirectory()
        let gate = TestGate()
        let importing = Task { await gate.wait() }

        CommunityHikeView.discardDownloads(at: directory, after: [nil, importing])

        await settleDelegateHop(until: "the discard to have had a chance to run")
        #expect(exists(directory))

        gate.open()
        await settleRemoval(of: directory)
        #expect(!exists(directory))
    }

    @Test("the directory outlives whichever finishes first")
    func bothMustFinishBeforeTheRemoval() async throws {
        let directory = try downloadDirectory()
        let downloadGate = TestGate()
        let importGate = TestGate()
        let download = Task { await downloadGate.wait() }
        let importing = Task { await importGate.wait() }

        CommunityHikeView.discardDownloads(at: directory, after: [download, importing])

        await settleDelegateHop(until: "both to be under way") { downloadGate.isHolding && importGate.isHolding }
        downloadGate.open()
        await settleDelegateHop(until: "the discard to have had a chance to run")
        #expect(exists(directory), "one of the two finishing is not enough")

        importGate.open()
        await settleRemoval(of: directory)
        #expect(!exists(directory))
    }

    /// The transport checks cancellation before it copies the photographs and
    /// not after, so a hiker who leaves during the copy still gets a detail.
    /// Taken, it would start a trail analysis that nothing can cancel any more
    /// and that may ask Overpass.
    @Test("a detail that lands after the hiker leaves is refused")
    func aCancelledLoadRefusesTheDetail() async throws {
        // Never created, because the stub writes nothing.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommunityHikeTest-\(UUID().uuidString)", isDirectory: true)
        let transport = StubCommunityTransport()
        transport.detailResult = .success(
            CommunityHikeDetail(
                listing: .stub(),
                route: Fixture.ridgeRoute,
                trackDescription: "A ridge walk",
                photoPins: [],
                photoFileURLs: [],
                photosOnRecord: 0
            )
        )
        // Held where the real transport copies photographs, past its last
        // cancellation check.
        let gate = TestGate()
        transport.beforeDetailReturns = { await gate.wait() }

        let load = Task {
            try await CommunityHikeView.detail(
                of: .stub(),
                from: transport,
                downloadingInto: directory
            )
        }
        await settleDelegateHop(until: "the detail request to reach the transport") {
            !transport.recording.detailRequests.isEmpty
        }

        load.cancel()
        gate.open()

        await #expect(throws: CancellationError.self) {
            try await load.value
        }
    }

    @Test("nothing in flight removes the directory at once")
    func nothingPendingRemovesImmediately() async throws {
        let directory = try downloadDirectory()

        CommunityHikeView.discardDownloads(at: directory, after: [nil, nil])

        await settleRemoval(of: directory)
        #expect(!exists(directory))
    }

    /// The first visit's discard is still waiting when the same hike is opened
    /// again, and it knows nothing of the second visit's work. Only the visit
    /// in the directory's name keeps the two apart.
    @Test("a reopened preview keeps the photographs the last visit's cleanup wanted")
    func aReopenedVisitOutlivesTheDiscardOfTheOneBeforeIt() async throws {
        let listing = CommunityListing.stub()
        let left = CommunityStaging.previewDirectory(of: listing, in: UUID())
        let reopened = CommunityStaging.previewDirectory(of: listing, in: UUID())
        #expect(left != reopened, "two visits to one listing were handed one directory")

        try photograph(in: left)
        let photo = try photograph(in: reopened)

        // The download the hiker backed out of, still going.
        let gate = TestGate()
        let stranded = Task { await gate.wait() }
        CommunityHikeView.discardDownloads(at: left, after: [stranded, nil])

        await settleDelegateHop(until: "the download to be under way") { gate.isHolding }
        gate.open()
        await settleRemoval(of: left)
        #expect(
            exists(photo),
            "the departed visit's cleanup took the reopened preview's photographs"
        )
        remove(reopened)
    }

    /// A push over an open preview is not the hiker leaving it, so the screen
    /// that comes back has to find its own downloads.
    @Test("a preview pushed over and returned to keeps one directory")
    func oneVisitKeepsOneDirectoryAcrossAPush() throws {
        let listing = CommunityListing.stub()
        let visit = UUID()

        let onOpening = CommunityStaging.previewDirectory(of: listing, in: visit)
        let photo = try photograph(in: onOpening)
        let onReturning = CommunityStaging.previewDirectory(of: listing, in: visit)

        #expect(onOpening == onReturning, "one visit was given two directories")
        #expect(exists(photo))
        remove(onOpening)
    }

    /// A pin on the map pushes a second preview over an open one, whose
    /// photographs are still in use underneath.
    @Test("backing out of a preview pushed over another spares the first")
    func aPushedPreviewsDiscardSparesTheOneUnderneath() async throws {
        let underneath = CommunityStaging.previewDirectory(
            of: .stub(id: "listing-1"),
            in: UUID()
        )
        let pushedOver = CommunityStaging.previewDirectory(
            of: .stub(id: "listing-2"),
            in: UUID()
        )
        let photo = try photograph(in: underneath)
        try photograph(in: pushedOver)

        CommunityHikeView.discardDownloads(at: pushedOver, after: [nil, nil])

        await settleRemoval(of: pushedOver)
        #expect(exists(photo), "backing out of the pushed preview took the first one's photographs")
        remove(underneath)
    }
}
