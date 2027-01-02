//
//  HikePhotoDisplayTests.swift
//  OpenHikesTests
//
//  The distinctions the gallery hangs on: a photo whose pixels have not been
//  decoded *yet*, one this device has no file for, and one whose file is here
//  and will not decode.
//
//  ``HikePhotoStore/displayImage(for:)`` answers all three with `nil`, and the
//  page that reads it used to draw a spinner for every one — so a hike listing
//  a photo whose file had gone showed a viewer that never resolved, with no
//  message and nothing to press. ``HikePhotoLoader`` is what turns them into
//  different values, and this suite is what holds them apart.
//
//  The middle one is not an edge case: photo files stay on the device the
//  photo was added on, so every photo of a hike walked with another phone is
//  in that state on this one, and it is the state the strip, the map callout
//  and the viewer all have to be able to name.
//
//  Every store here is rooted in a temporary directory, never
//  `HikePhotoStore.shared`: these suites run in parallel with the host app,
//  which writes into the real one.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing
import UIKit

@Suite("Hike photo display")
struct HikePhotoDisplayTests {
    /// `nil` for anything that is not a failure, so an assertion can name the
    /// reason it expects rather than only that something went wrong.
    private static func unavailability(_ display: PhotoDisplay) -> PhotoUnavailability? {
        guard case .unavailable(let reason) = display else { return nil }
        return reason
    }

    private static func picture(_ display: PhotoDisplay) -> UIImage? {
        guard case .ready(let loaded) = display else { return nil }
        return loaded
    }

    private static func isReady(_ display: PhotoDisplay) -> Bool {
        picture(display) != nil
    }

    private static func isLoading(_ display: PhotoDisplay) -> Bool {
        if case .loading = display { return true }
        return false
    }

    /// Bytes under the name a photo claims, without asking the store to write
    /// them: the only way to put a file the decoder will refuse where a photo
    /// says its picture is. ``HikePhotoStore/store(_:capturedAt:coordinate:)``
    /// sniffs the format and would refuse these outright.
    private static func writeUndecodableFile(
        for photo: HikePhoto,
        in store: HikePhotoStore
    ) throws {
        try FileManager.default.createDirectory(
            at: store.directory,
            withIntermediateDirectories: true
        )
        try Data("not a picture".utf8).write(to: store.url(for: photo), options: .atomic)
    }

    @Test("a photo whose file was never written is missing, not loading")
    func displayReportsMissingFile() async throws {
        let sandbox = PhotoStoreSandbox()
        // What a mirrored row looks like on a second device, and what a hike
        // keeps after its pixels have gone: valid metadata, nothing on disk
        // under the name it claims.
        let photo = HikePhoto()
        try #require(
            !FileManager.default.fileExists(
                atPath: sandbox.store.url(for: photo).path
            )
        )

        let display = await HikePhotoLoader.display(for: photo, in: sandbox.store)

        #expect(Self.unavailability(display) == .notOnThisDevice)
    }

    /// The two failures have to stay apart: only this one is worth a "Try
    /// Again", and only the other one is worth explaining that photo files
    /// don't travel.
    @Test("a file that is there but cannot be decoded is unreadable, not missing")
    func displayReportsUnreadableFile() async throws {
        let sandbox = PhotoStoreSandbox()
        let photo = HikePhoto()
        try Self.writeUndecodableFile(for: photo, in: sandbox.store)

        let display = await HikePhotoLoader.display(for: photo, in: sandbox.store)

        #expect(Self.unavailability(display) == .unreadable)
    }

    /// The third empty answer, and the one that must not be confused with the
    /// first. A row read out of a `<wpt>` has no file for the same reason it
    /// never will: GPX cannot carry pixels. Reporting ``notOnThisDevice`` for
    /// it would tell the hiker to go and look on a phone where it has never
    /// been.
    @Test("a row that was never a picture says so, rather than blaming the device")
    func displayReportsPlaceOnly() async throws {
        let sandbox = PhotoStoreSandbox()
        let photo = HikePhoto(isPlaceOnly: true)
        try #require(
            !FileManager.default.fileExists(
                atPath: sandbox.store.url(for: photo).path
            )
        )

        let display = await HikePhotoLoader.display(for: photo, in: sandbox.store)

        #expect(Self.unavailability(display) == .placeOnly)
    }

    /// The strip reads through the same decision, so the tile cannot disagree
    /// with the page it opens.
    @Test("the strip's tile says the same about a row that was never a picture")
    func thumbnailReportsPlaceOnly() async {
        let sandbox = PhotoStoreSandbox()
        let photo = HikePhoto(isPlaceOnly: true)

        let display = await HikePhotoLoader.thumbnail(for: photo, in: sandbox.store)

        #expect(Self.unavailability(display) == .placeOnly)
    }

    @Test("a photo whose file is there decodes to an image")
    func displayReturnsTheImage() async throws {
        let sandbox = PhotoStoreSandbox()
        let data = SamplePhoto.png
        try #require(!data.isEmpty)
        let photo = try #require(
            await offMain { sandbox.store.store(data, capturedAt: .now, coordinate: nil) }
        )

        let display = await HikePhotoLoader.display(for: photo, in: sandbox.store)

        #expect(Self.isReady(display))
    }

    /// The one case that must *not* report a failure: a cancelled load has
    /// observed nothing about the file, and a page that recorded
    /// ``PhotoDisplay/unavailable`` for it would offer to delete a photo it
    /// never looked for.
    @Test("a cancelled load reports loading rather than failure")
    func cancelledDisplayReportsLoading() async throws {
        let sandbox = PhotoStoreSandbox()
        let photo = try #require(
            await offMain {
                sandbox.store.store(SamplePhoto.png, capturedAt: .now, coordinate: nil)
            }
        )

        let task = Task {
            await HikePhotoLoader.display(for: photo, in: sandbox.store)
        }
        task.cancel()

        #expect(Self.isLoading(await task.value))
    }

    // MARK: - The strip's read

    /// The two pictures a store has of a photo.
    nonisolated private struct TwoPictures: HikePhotoReading {
        let small = UIImage()
        let full = UIImage()

        func thumbnail(for photo: HikePhoto) -> UIImage? { small }
        func displayImage(for photo: HikePhoto) -> UIImage? { full }
        func hasImage(for photo: HikePhoto) -> Bool { true }
    }

    @Test("the strip draws the thumbnail, and the page the full picture")
    func eachReadHasItsOwnPicture() async {
        let store = TwoPictures()

        let tile = await HikePhotoLoader.thumbnail(for: HikePhoto(), in: store)
        let page = await HikePhotoLoader.display(for: HikePhoto(), in: store)

        #expect(Self.picture(tile) === store.small)
        #expect(Self.picture(page) === store.full)
    }

    /// The tile answers the same three ways the page does, because it draws a
    /// different placeholder for each: a photo whose file is on another device
    /// used to be indistinguishable from one still decoding, which is a tile
    /// that stays broken with nothing said about it.
    @Test("a thumbnail with no file behind it reports the same missing state")
    func thumbnailReportsMissingFile() async {
        let sandbox = PhotoStoreSandbox()

        let display = await HikePhotoLoader.thumbnail(for: HikePhoto(), in: sandbox.store)

        #expect(Self.unavailability(display) == .notOnThisDevice)
    }

    @Test("a thumbnail whose file cannot be decoded is unreadable, not missing")
    func thumbnailReportsUnreadableFile() async throws {
        let sandbox = PhotoStoreSandbox()
        let photo = HikePhoto()
        try Self.writeUndecodableFile(for: photo, in: sandbox.store)

        let display = await HikePhotoLoader.thumbnail(for: photo, in: sandbox.store)

        #expect(Self.unavailability(display) == .unreadable)
    }

    @Test("a thumbnail is rendered from the stored photo")
    func thumbnailReturnsTheImage() async throws {
        let sandbox = PhotoStoreSandbox()
        let photo = try #require(
            await offMain {
                sandbox.store.store(SamplePhoto.png, capturedAt: .now, coordinate: nil)
            }
        )

        let display = await HikePhotoLoader.thumbnail(for: photo, in: sandbox.store)

        #expect(Self.isReady(display))
    }

    /// Same rule as the page's: a cancelled tile has observed nothing, and a
    /// tile that drew the "not on this device" glyph because it was scrolled
    /// past would be inventing news.
    @Test("a cancelled thumbnail reports loading rather than failure")
    func cancelledThumbnailReportsLoading() async {
        let sandbox = PhotoStoreSandbox()

        let task = Task {
            await HikePhotoLoader.thumbnail(for: HikePhoto(), in: sandbox.store)
        }
        task.cancel()

        #expect(Self.isLoading(await task.value))
    }

    // MARK: - A panorama

    private static func stored(width: Int, height: Int, in store: HikePhotoStore) async throws -> HikePhoto {
        let data = try #require(SamplePhoto.image(width: width, height: height).jpegData(compressionQuality: 0.9))
        return try #require(await offMain { store.store(data, capturedAt: .now, coordinate: nil) })
    }

    /// Five times as wide as it is high, on its side and upright.
    @Test("a panorama's thumbnail is as high as any photograph's", arguments: [(8000, 1600), (1600, 8000)])
    func panoramaThumbnailFillsItsFrame(width: Int, height: Int) async throws {
        let sandbox = PhotoStoreSandbox()
        let photo = try await Self.stored(width: width, height: height, in: sandbox.store)

        for store in [sandbox.store, HikePhotoStore(storageRoot: sandbox.root)] {
            let tile = try #require(await offMain { store.thumbnail(for: photo) })
            #expect(min(tile.size.width, tile.size.height) >= 383)
            #expect(max(tile.size.width, tile.size.height) <= 2048)
        }
    }

    @Test("a panorama is shown with as many pixels as a 4:3 photograph")
    func panoramaPageHasTheArea() async throws {
        let sandbox = PhotoStoreSandbox()
        let panorama = try await Self.stored(width: 8000, height: 1600, in: sandbox.store)
        let common = try await Self.stored(width: 4032, height: 3024, in: sandbox.store)

        let wide = try #require(await offMain { sandbox.store.displayImage(for: panorama) }).size
        let usual = try #require(await offMain { sandbox.store.displayImage(for: common) }).size

        #expect(usual == CGSize(width: 2688, height: 2016))
        let area = usual.width * usual.height
        #expect((wide.width * wide.height).isApproximatelyEqual(to: area, relativeTolerance: 0.01))
    }

    /// Its thumbnail looks like one 1.8.1 made, at every launch.
    @Test("a photograph with no more pixels than its thumbnail has it written once")
    func smallPhotographIsNotWrittenAgain() async throws {
        let sandbox = PhotoStoreSandbox()
        let photo = try await Self.stored(width: 512, height: 288, in: sandbox.store)
        let file = sandbox.store.directory.appending(path: "Thumbnails").appending(path: photo.thumbnailFileName)
        _ = try #require(await offMain { sandbox.store.thumbnail(for: photo) })
        let long = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: long], ofItemAtPath: file.path)

        let relaunched = HikePhotoStore(storageRoot: sandbox.root)
        _ = try #require(await offMain { relaunched.thumbnail(for: photo) })

        let written = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        #expect(written == long)
    }

    /// The thumbnails 1.8.1 left on disk are 512 on the long edge.
    @Test("a low thumbnail on disk is made again, and kept where the photograph is not here")
    func lowThumbnailIsMadeAgain() async throws {
        let sandbox = PhotoStoreSandbox()
        let photo = try await Self.stored(width: 8000, height: 1600, in: sandbox.store)
        let file = sandbox.store.directory.appending(path: "Thumbnails").appending(path: photo.thumbnailFileName)
        let low = try #require(SamplePhoto.image(width: 512, height: 102).jpegData(compressionQuality: 0.8))
        try low.write(to: file)

        let again = try #require(await offMain { sandbox.store.thumbnail(for: photo) })
        #expect(again.size.height >= 383)

        try low.write(to: file)
        try FileManager.default.removeItem(at: sandbox.store.url(for: photo))
        let relaunched = HikePhotoStore(storageRoot: sandbox.root)
        let kept = try #require(await offMain { relaunched.thumbnail(for: photo) })
        #expect(kept.size.width == 512)
    }
}
