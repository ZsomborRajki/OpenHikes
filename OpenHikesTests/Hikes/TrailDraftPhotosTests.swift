//
//  TrailDraftPhotosTests.swift
//  OpenHikesTests
//
//  The Wikimedia Commons photographs the trail maker finds: what a search
//  adds, what a second one leaves out, what turning them off deletes, and
//  what a save keeps — credited, and never the hiker's own to publish.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Synchronization
import Testing

@MainActor
@Suite("Trail draft photos")
struct TrailDraftPhotosTests {
    /// Commons, writing a real image into the directory for each spot it
    /// was built with and writing down what it was told was already shown.
    nonisolated private final class StubSource: CommonsPhotoSourcing, Sendable {
        let spots: [CLLocationCoordinate2D]
        private let told = Mutex<[Set<URL>]>([])

        init(_ spots: [CLLocationCoordinate2D]) { self.spots = spots }

        var avoided: [Set<URL>] { told.withLock { $0 } }

        @concurrent
        func photos(
            along route: [RouteCoordinate],
            downloadingInto directory: URL,
            progress _: @Sendable (CommonsRouteProgress) async -> Void
        ) async -> [CommonsPhoto] {
            []
        }

        @concurrent
        func photos(
            in area: CommunitySearchArea,
            avoiding shown: Set<URL>,
            downloadingInto directory: URL
        ) async throws -> [CommonsPhoto] {
            told.withLock { $0.append(shown) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return try spots.enumerated().compactMap { index, spot in
                let photo = TrailDraftPhotosTests.photo(index, at: spot, in: directory)
                guard !shown.contains(photo.credit.license.sourceURL) else { return nil }
                try SamplePhoto.png.write(to: photo.fileURL)
                return photo
            }
        }
    }

    nonisolated private static func photo(
        _ index: Int,
        at spot: CLLocationCoordinate2D,
        in directory: URL
    ) -> CommonsPhoto {
        CommonsPhoto(
            pin: CommunityPhotoPin(capturedAt: Date(timeIntervalSince1970: 1_600_000_000), coordinate: spot),
            fileURL: directory.appendingPathComponent("commons-\(index).jpeg"),
            credit: CommonsPhotoCredit(
                author: "Hiker \(index)",
                license: HikePhotoLicense(
                    name: "CC BY-SA 4.0",
                    url: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/"),
                    sourceURL: URL(string: "https://commons.wikimedia.org/wiki/File:\(index).jpg")
                        ?? URL(filePath: "/")
                )
            )
        )
    }

    private static let area = CommunitySearchArea(
        coordinate: CLLocationCoordinate2D(latitude: 47.6, longitude: 13.0),
        radiusMeters: 1000
    )

    /// The ridge fixture's own points, so a photograph is on the line, and
    /// one a kilometre east of it, which is not.
    private static let onTheLine = Fixture.ridgeRoute[2].clCoordinate
    private static let offTheLine = CLLocationCoordinate2D(
        latitude: Fixture.ridgeRoute[2].latitude,
        longitude: Fixture.ridgeRoute[2].longitude + 0.013
    )

    private static func searched(_ photos: TrailDraftPhotos) async {
        photos.search(in: area)
        await settleDelegateHop(until: "the photographs to be found") { !photos.isSearching }
    }

    // MARK: - Searching

    @Test("a launch with no source cannot ask")
    func noSourceNoSearch() {
        let photos = TrailDraftPhotos(source: nil, root: Scratch.path())

        #expect(!photos.isAvailable)
        #expect(!photos.search(in: Self.area))
    }

    @Test("a search adds what it found, and a second leaves out what is already shown")
    func searchesAccumulate() async {
        let root = Scratch.path()
        let source = StubSource([Self.onTheLine, Self.offTheLine])
        let photos = TrailDraftPhotos(source: source, root: root)

        await Self.searched(photos)
        #expect(photos.photos.count == 2)

        await Self.searched(photos)
        #expect(photos.photos.count == 2, "the same two again add nothing")
        #expect(source.avoided.last == Set(photos.photos.map(\.credit.license.sourceURL)))
    }

    @Test("a second search while one is out is refused")
    func oneSearchAtATime() {
        let photos = TrailDraftPhotos(source: StubSource([Self.onTheLine]), root: Scratch.path())

        #expect(photos.search(in: Self.area))
        #expect(!photos.search(in: Self.area))
        photos.cancelSearch()
        #expect(!photos.isSearching)
    }

    @Test("clearing forgets the photographs and deletes their files")
    func clearDeletesTheFiles() async throws {
        let root = Scratch.path()
        let photos = TrailDraftPhotos(source: StubSource([Self.onTheLine]), root: root)
        await Self.searched(photos)
        let file = try #require(photos.photos.first?.fileURL)
        let before = photos.directory

        photos.clear()

        #expect(photos.photos.isEmpty)
        #expect(photos.directory != before, "the next search writes somewhere new")
        await settleDelegateHop(until: "the photograph's file to be deleted") {
            !FileManager.default.fileExists(atPath: file.path)
        }
    }

    /// The sweep runs off the main actor, so a search may already be writing
    /// into this drawing's directory by the time it lists the root.
    @Test("a launch sweeps what an earlier one left, and keeps this drawing's", .timeLimit(.minutes(1)))
    func launchSweepsEarlierLaunches() async throws {
        let root = Scratch.path()
        let earlier = root.appendingPathComponent("earlier", isDirectory: true)
        try FileManager.default.createDirectory(at: earlier, withIntermediateDirectories: true)
        try SamplePhoto.png.write(to: earlier.appendingPathComponent("left.jpeg"))

        let photos = TrailDraftPhotos(source: StubSource([Self.onTheLine]), root: root)
        await Self.searched(photos)
        let file = try #require(photos.photos.first?.fileURL)

        await settleDelegateHop(until: "the earlier launch's directory to be swept") {
            !FileManager.default.fileExists(atPath: earlier.path)
        }
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: - What a save keeps

    @Test("only the photographs the line passes are kept, pinned onto it")
    func onlyThoseOnTheLine() throws {
        let directory = Scratch.path()
        let near = Self.photo(0, at: Self.onTheLine, in: directory)
        let far = Self.photo(1, at: Self.offTheLine, in: directory)

        let kept = TrailDraftPhotos.onTrail([far, near], along: Fixture.ridgeRoute)

        #expect(kept.map(\.credit.author) == ["Hiker 0"])
        let pin = try #require(kept.first?.pin.coordinate)
        #expect(pin.latitude.isApproximatelyEqual(to: Self.onTheLine.latitude, absoluteTolerance: 0.0001))
    }

    @Test("a hand-off takes the files with it, so a discard after it deletes nothing it needs")
    func handOffKeepsTheFiles() async throws {
        let root = Scratch.path()
        let photos = TrailDraftPhotos(source: StubSource([Self.onTheLine, Self.offTheLine]), root: root)
        await Self.searched(photos)

        let handOff = try #require(photos.handOff())
        photos.clear()
        let placed = try #require(await handOff.placed(along: Fixture.ridgeRoute))

        #expect(placed.photos.map(\.credit.author) == ["Hiker 0"], "only the one the line passes")
        #expect(placed.directory == handOff.directory)
        #expect(photos.photos.isEmpty)
        #expect(handOff.directory != photos.directory)
        let kept = try #require(placed.photos.first)
        #expect(FileManager.default.fileExists(atPath: kept.fileURL.path))
    }

    /// The save of an ordinary drawing: no search was asked, so there is
    /// nothing to place, and the line it saved is never read for it.
    @Test("a drawing with no photographs hands nothing over")
    func nothingFoundNothingHanded() {
        let photos = TrailDraftPhotos(source: StubSource([Self.onTheLine]), root: Scratch.path())

        #expect(photos.handOff() == nil)
    }

    @Test("a line that passes none places nothing, and the files go")
    func nothingOnTheLine() async throws {
        let photos = TrailDraftPhotos(source: StubSource([Self.offTheLine]), root: Scratch.path())
        await Self.searched(photos)
        let handOff = try #require(photos.handOff())

        #expect(await handOff.placed(along: Fixture.ridgeRoute) == nil)
        await settleDelegateHop(until: "the hand-off directory was deleted") {
            !FileManager.default.fileExists(atPath: handOff.directory.path)
        }
    }

    @Test("the copies are credited, licensed, never the hiker's own, and not copied twice")
    func theCopiesAreCredited() async throws {
        let root = Scratch.path()
        let sandbox = PhotoStoreSandbox()
        let photos = TrailDraftPhotos(source: StubSource([Self.onTheLine]), root: root)
        await Self.searched(photos)
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let handOff = try #require(await photos.handOff()?.placed(along: hike.route))

        let missed = await handOff.attach(to: hike, store: sandbox.store)
        let again = await handOff.attach(to: hike, store: sandbox.store)

        #expect(missed == nil)
        #expect(again == nil)
        let copy = try #require(hike.photos.first)
        #expect(hike.photos.count == 1)
        #expect(copy.importedAuthorName == "Hiker 0")
        #expect(copy.license?.name == "CC BY-SA 4.0")
        #expect(copy.matchEvidence == .place)
        #expect(!copy.isOwn, "somebody else's photograph is never offered for publishing")
    }

    @Test("a drawn trail whose copies are deleted is not given them again")
    func deletedCopiesStayDeleted() async throws {
        let sandbox = PhotoStoreSandbox()
        let photos = TrailDraftPhotos(source: StubSource([Self.onTheLine]), root: Scratch.path())
        await Self.searched(photos)
        let hike = Fixture.hike(in: try Fixture.modelContext())
        let handOff = try #require(await photos.handOff()?.placed(along: hike.route))
        #expect(await handOff.attach(to: hike, store: sandbox.store) == nil)
        let copy = try #require(hike.photos.first)

        HikePhotoImport.remove(copy, from: hike, store: sandbox.store)

        #expect(hike.photos.isEmpty)
        #expect(!HikeCommonsPhotos.isOwed(hike, along: hike.route))
    }
}
