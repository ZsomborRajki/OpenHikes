//
//  PhotoViewerDeletionTests.swift
//  OpenHikesTests
//
//  Where the hike's gallery rests once its Delete is answered (#1719). A
//  removal that lands moves it to a neighbor, or closes a gallery of one; a
//  removal the store refuses puts the photograph back, and the gallery has to
//  stay on it rather than on the neighbor it would have moved to, or, in a
//  gallery of one, on no page at all. The refusal goes through the same save
//  seam ``HikePhotoImport`` takes, so nothing here asks a disk to fail.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Photo viewer deletion")
struct PhotoViewerDeletionTests {
    /// Fixed, so the gallery's order depends on nothing but these.
    private static let firstShutter = Date(timeIntervalSince1970: 1_750_000_000)

    private static let refusingSave: (ModelContext) throws -> Void = { _ in
        throw CocoaError(.fileWriteUnknown)
    }

    /// A saved hike holding `count` photographs a minute apart, and those
    /// photographs in gallery order.
    private static func gallery(of count: Int, in context: ModelContext) throws -> (Hike, [HikePhoto]) {
        let hike = Fixture.hike(in: context)
        for minute in 0..<count {
            hike.addPhoto(HikePhoto(capturedAt: firstShutter.addingTimeInterval(Double(minute) * 60)))
        }
        try context.save()
        return (hike, hike.photos.inGalleryOrder())
    }

    @Test("a gallery of one has no page left once its photograph has gone")
    func lastPhotoLeavesNoPage() throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let (hike, photos) = try Self.gallery(of: 1, in: context)

        let deletion = try #require(PhotoViewerDeletion.delete(
            photos[0],
            from: hike,
            among: photos,
            store: sandbox.store,
            save: { try $0.save() }
        ))

        #expect(deletion.page == nil)
        #expect(!deletion.isRefused)
        #expect(hike.photos.isEmpty)
    }

    @Test("a gallery of one stays on its photograph when the store refuses")
    func refusedLastPhotoStaysOnIt() throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let (hike, photos) = try Self.gallery(of: 1, in: context)

        let deletion = try #require(PhotoViewerDeletion.delete(
            photos[0],
            from: hike,
            among: photos,
            store: sandbox.store,
            save: Self.refusingSave
        ))

        // Not `nil`: that page is no page, over a photograph still in the
        // hike, with no Delete to try again from.
        #expect(deletion.page == photos[0].id)
        #expect(deletion.isRefused)
        #expect(hike.photos.map(\.id) == [photos[0].id])
    }

    @Test("a deleted photograph hands the gallery to the one after it, or before it at the end")
    func deletedPhotoMovesToANeighbor() throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let (hike, photos) = try Self.gallery(of: 3, in: context)

        let middle = try #require(PhotoViewerDeletion.delete(
            photos[1],
            from: hike,
            among: photos,
            store: sandbox.store,
            save: { try $0.save() }
        ))
        #expect(middle.page == photos[2].id)
        #expect(!middle.isRefused)

        let remaining = hike.photos.inGalleryOrder()
        let last = try #require(PhotoViewerDeletion.delete(
            photos[2],
            from: hike,
            among: remaining,
            store: sandbox.store,
            save: { try $0.save() }
        ))
        #expect(last.page == photos[0].id)
        #expect(!last.isRefused)
        #expect(hike.photos.map(\.id) == [photos[0].id])
    }

    @Test("a refused delete keeps the gallery on the photograph, not on its neighbor")
    func refusedPhotoKeepsItsPage() throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let (hike, photos) = try Self.gallery(of: 2, in: context)

        let deletion = try #require(PhotoViewerDeletion.delete(
            photos[0],
            from: hike,
            among: photos,
            store: sandbox.store,
            save: Self.refusingSave
        ))

        #expect(deletion.page == photos[0].id)
        #expect(deletion.isRefused)
        #expect(Set(hike.photos.map(\.id)) == Set(photos.map(\.id)))
    }

    @Test("a photograph that another device deleted under the question moves nothing")
    func photoAlreadyGoneMovesNothing() throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let (hike, photos) = try Self.gallery(of: 3, in: context)
        hike.removePhoto(id: photos[2].id)

        let deletion = PhotoViewerDeletion.delete(
            photos[2],
            from: hike,
            among: hike.photos.inGalleryOrder(),
            store: sandbox.store,
            save: { try $0.save() }
        )

        #expect(deletion == nil)
        #expect(hike.photos.count == 2)
    }

    /// A deletion on another device takes photographs out of the list under an
    /// open gallery: five in it, and which page it rests on afterwards.
    @Test(
        "the gallery rests on the nearest photograph left",
        arguments: [
            (current: 2, gone: [2], expected: 3),
            (current: 4, gone: [4], expected: 3),
            (current: 2, gone: [1, 2, 3], expected: 4),
            (current: 3, gone: [2, 3, 4], expected: 1),
            (current: 2, gone: [0, 4], expected: 2),
            (current: 2, gone: [0, 1, 2, 3, 4], expected: nil),
        ] as [(current: Int, gone: [Int], expected: Int?)]
    )
    func galleryRestsOnTheNearestLeft(current: Int, gone: [Int], expected: Int?) {
        let before = (0..<5).map { _ in UUID() }
        let now = before.indices.filter { !gone.contains($0) }.map { before[$0] }

        let page = PhotoViewerDeletion.page(leaving: before[current], of: before, for: now)

        #expect(page == expected.map { before[$0] })
    }
}
