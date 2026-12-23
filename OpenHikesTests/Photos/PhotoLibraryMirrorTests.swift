//
//  PhotoLibraryMirrorTests.swift
//  OpenHikesTests
//
//  The opt-in second copy: what ``HikePhotoImport`` hands the photo library
//  when a user has asked for their hike photos to land there too.
//
//  Driven through ``PhotoLibraryWriting`` rather than through PhotoKit, for
//  the same reasons the read side is stubbed: an add-only authorization prompt
//  cannot be answered from a test, and a suite has no business writing assets
//  into whatever library the machine running it happens to have.
//
//  What is being pinned is a promise rather than a mechanism. The setting says
//  "this photo, in my library"; a copy that arrives with no date and no place
//  sorts into Recents under the moment it was filed and appears nowhere in
//  Places, on a picture the app could say both of. The app knows when the
//  shutter fired and which point of the trail the hiker was standing on —
//  both of those have to leave with the bytes.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization
import Testing
#if canImport(UIKit)
import UIKit
#endif

@Suite("Photo library mirror")
struct PhotoLibraryMirrorTests {
    private static let latitude: Double = 47.6300
    private static let longitude: Double = 12.8600
    /// Fixed and firmly in the past, so "the moment it was taken" is
    /// distinguishable from "the moment it was filed" — which is the whole
    /// difference being tested, and which a `.now` fixture would hide.
    static let capturedAt = Date(timeIntervalSince1970: 1_750_000_000)

    @Test("a mirrored photo carries the moment it was taken")
    func mirrorCarriesTheCaptureDate() async throws {
        let sandbox = PhotoStoreSandbox()
        let writer = StubPhotoLibraryWriter()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let data = PhotoDiscoveryFixture.sampleImageData()

        _ = await HikePhotoImport.add(
            data,
            to: hike,
            coordinate: nil,
            mirroredBy: writer,
            capturedAt: Self.capturedAt,
            store: sandbox.store
        )

        let saved = try #require(writer.saves.last)
        #expect(saved.byteCount == data.count, "the picture itself still goes over")
        #expect(saved.capturedAt == Self.capturedAt)
        #expect(
            saved.capturedAt != saved.filedAt,
            "a copy dated when it was filed is the bug this pins"
        )
    }

    @Test("a mirrored photo carries the point of the trail it was taken on")
    func mirrorCarriesTheCoordinate() async throws {
        let sandbox = PhotoStoreSandbox()
        let writer = StubPhotoLibraryWriter()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let coordinate = CLLocationCoordinate2D(
            latitude: Self.latitude,
            longitude: Self.longitude
        )

        _ = await HikePhotoImport.add(
            PhotoDiscoveryFixture.sampleImageData(),
            to: hike,
            coordinate: coordinate,
            mirroredBy: writer,
            capturedAt: Self.capturedAt,
            store: sandbox.store
        )

        let saved = try #require(writer.saves.last)
        #expect(saved.latitude == Self.latitude)
        #expect(saved.longitude == Self.longitude)
    }

    /// A photograph the app genuinely cannot place — location refused, or a
    /// hike with no route point to stand on. Writing a coordinate here would
    /// mean inventing one, and a pin on a map reads as a fact.
    @Test("a photo the app cannot place is dated but not placed")
    func mirrorOmitsAnAbsentCoordinate() async throws {
        let sandbox = PhotoStoreSandbox()
        let writer = StubPhotoLibraryWriter()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        _ = await HikePhotoImport.add(
            PhotoDiscoveryFixture.sampleImageData(),
            to: hike,
            coordinate: nil,
            mirroredBy: writer,
            capturedAt: Self.capturedAt,
            store: sandbox.store
        )

        let saved = try #require(writer.saves.last)
        #expect(saved.latitude == nil)
        #expect(saved.longitude == nil)
        #expect(saved.capturedAt == Self.capturedAt)
    }

    /// What the camera hands over goes through an overload of its own, which
    /// has to pass the writer on.
    @Test("a frame from the camera is mirrored, dated by its shutter")
    func cameraFrameIsMirrored() async throws {
        let sandbox = PhotoStoreSandbox()
        let writer = StubPhotoLibraryWriter()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let image = try #require(PhotoImage(data: PhotoDiscoveryFixture.sampleImageData()))

        let photo = try #require(
            await HikePhotoImport.add(
                captured: CapturedFrame(image: image, capturedAt: Self.capturedAt),
                to: hike,
                coordinate: nil,
                mirroredBy: writer,
                store: sandbox.store
            )
        )

        #expect(writer.saves.count == 1)
        #expect(writer.saves.last?.capturedAt == Self.capturedAt)
        #expect(photo.assetLocalIdentifier == writer.saves.last?.createdAsset)
    }

    /// The setting is off by default and is the only thing that puts a copy in
    /// somebody's library. A mirror that happened anyway would be the app
    /// writing to the photo library uninvited, and would show here as a second
    /// commit, the one that links the photograph to its copy.
    @Test("nothing is mirrored without a writer")
    func mirrorIsSkippedWithoutAWriter() async throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        var commits = 0
        let photo = await HikePhotoImport.add(
            PhotoDiscoveryFixture.sampleImageData(),
            to: hike,
            coordinate: nil,
            capturedAt: Self.capturedAt,
            store: sandbox.store,
            save: { modelContext in
                commits += 1
                try modelContext.save()
            }
        )

        #expect(photo != nil, "the app's own copy is written either way")
        #expect(photo?.assetLocalIdentifier == nil)
        #expect(commits == 1)
    }

    /// The ordering ``HikePhotoImport`` exists to guarantee, seen from the
    /// mirror's side: bytes that are not an image never reach the library,
    /// because the app's own copy is what everything downstream hangs off.
    @Test("bytes that are not an image are never mirrored")
    func mirrorIsSkippedForNonImageBytes() async throws {
        let sandbox = PhotoStoreSandbox()
        let writer = StubPhotoLibraryWriter()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        let photo = await HikePhotoImport.add(
            Data("not a picture".utf8),
            to: hike,
            coordinate: nil,
            mirroredBy: writer,
            capturedAt: Self.capturedAt,
            store: sandbox.store
        )

        #expect(photo == nil)
        #expect(writer.saves.isEmpty)
    }

    /// The library copy and the app's copy have to be the same photograph
    /// making the same claims. ``HikePhoto`` is what the gallery and the map
    /// read, so it is what the mirror agrees with — not the arguments that
    /// happened to be passed alongside it.
    @Test("the mirrored copy says what the stored photo says")
    func mirrorAgreesWithTheStoredPhoto() async throws {
        let sandbox = PhotoStoreSandbox()
        let writer = StubPhotoLibraryWriter()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let coordinate = CLLocationCoordinate2D(
            latitude: Self.latitude,
            longitude: Self.longitude
        )

        let photo = try #require(
            await HikePhotoImport.add(
                PhotoDiscoveryFixture.sampleImageData(),
                to: hike,
                coordinate: coordinate,
                mirroredBy: writer,
                capturedAt: Self.capturedAt,
                store: sandbox.store
            )
        )

        let saved = try #require(writer.saves.last)
        #expect(saved.capturedAt == photo.capturedAt)
        #expect(saved.latitude == photo.coordinate?.latitude)
        #expect(saved.longitude == photo.coordinate?.longitude)
        #expect(
            saved.fileExtension == photo.pathExtension,
            "the resource is named for the format the bytes really are"
        )
    }

    /// Where the mirror *runs*, which is the one thing about it that was a
    /// crash rather than a hitch.
    ///
    /// ``HikePhotoImport/add(_:to:coordinate:mirroredBy:)`` is
    /// `@MainActor`, and under approachable concurrency a bare
    /// `nonisolated async` callee runs on its caller's executor — so a `save`
    /// that does not say otherwise is a main-thread function wearing an
    /// `await`. That cost the real writer two things at once: PhotoKit's
    /// first-touch daemon handshake on the main thread, which
    /// ``MainThreadWatchdog`` reported as a half-second stall, and a
    /// `performChanges` block that inherited main-actor isolation from the
    /// body it was written in. PhotoKit runs that block on
    /// `com.apple.PHPhotoLibrary.changes`, so the isolation check Swift emits
    /// at the top of it trapped — `dispatch_assert_queue`, `EXC_BREAKPOINT`,
    /// on every mirrored save there has ever been.
    ///
    /// Read through the stub rather than the real writer because a suite has
    /// no photo library to write into, and the stub deliberately does not
    /// declare `@concurrent` of its own: what this asserts is that the
    /// *protocol* moves the call off the main actor, which is the half a
    /// conformance cannot put back.
    @Test("mirroring runs off the main actor")
    func mirroringStaysOffTheMainActor() async throws {
        let sandbox = PhotoStoreSandbox()
        let writer = StubPhotoLibraryWriter()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        _ = await HikePhotoImport.add(
            PhotoDiscoveryFixture.sampleImageData(),
            to: hike,
            coordinate: nil,
            mirroredBy: writer,
            capturedAt: Self.capturedAt,
            store: sandbox.store
        )

        let saved = try #require(writer.saves.last)
        #expect(
            !saved.onMainThread,
            "PhotoKit on the main thread is a stall and a trapped change block"
        )
    }
}

/// A photo library that records what it was asked to file, and files nothing.
///
/// The coordinate is unpacked into two optional `Double`s rather than kept as
/// a `CLLocationCoordinate2D?`: the type is not `Equatable`, and a comparison
/// hand-written at every assertion is one that eventually gets written wrong.
nonisolated final class StubPhotoLibraryWriter: PhotoLibraryWriting {
    struct Save: Sendable {
        let fileExtension: String
        let capturedAt: Date
        let latitude: Double?
        let longitude: Double?
        let data: Data
        var byteCount: Int { data.count }
        /// When the library was actually asked — which is what a copy carrying
        /// no creation date ends up dated by.
        let filedAt: Date
        /// Which thread the writer's own body landed on. Recorded rather than
        /// asserted here so the failure names the executor instead of trapping
        /// inside a stub — see `mirroringStaysOffTheMainActor`.
        let onMainThread: Bool
        /// The identifier this save answered with, as the library would name
        /// the asset it created — `nil` for a stub standing in for a refusal.
        let createdAsset: String?
    }

    /// Exposed as a plain array rather than as the `Mutex` itself: the testing
    /// macros capture each sub-expression of a condition, and a non-copyable
    /// value cannot be captured — so `#require(writer.lock.withLock(...))`
    /// does not compile at all.
    var saves: [Save] { recorded.withLock { $0 } }

    private let recorded = Mutex<[Save]>([])
    private let refuses: Bool
    private let afterCreation: (@MainActor @Sendable (String) async -> Void)?

    /// - Parameter refuses: Answer every save as a refused permission or a
    ///   failed write would, with no asset created.
    init(
        refuses: Bool = false,
        afterCreation: (@MainActor @Sendable (String) async -> Void)? = nil
    ) {
        self.refuses = refuses
        self.afterCreation = afterCreation
    }

    // Deliberately *without* `@concurrent`, unlike the requirement it
    // witnesses. A witness that carried it would hop off the main actor under
    // its own power and report a clean executor no matter what the protocol
    // said — which is exactly the reading `mirroringStaysOffTheMainActor` has
    // to be unable to get. Left plain, this body runs wherever the call
    // boundary puts it, so what it records is the protocol's promise rather
    // than the stub's.
    @discardableResult func save(
        _ data: Data,
        fileExtension: String,
        capturedAt: Date,
        coordinate: CLLocationCoordinate2D?
    ) async -> String? {
        let asset = record(
            fileExtension: fileExtension,
            capturedAt: capturedAt,
            coordinate: coordinate,
            data: data
        )
        if let asset { await afterCreation?(asset) }
        return asset
    }

    /// Split out of `save` only so `Thread.isMainThread` can be read at all:
    /// Foundation marks it unavailable from an asynchronous context, and this
    /// is the one stub whose whole job includes saying which thread it woke up
    /// on.
    private func record(
        fileExtension: String,
        capturedAt: Date,
        coordinate: CLLocationCoordinate2D?,
        data: Data
    ) -> String? {
        recorded.withLock { saves in
            let createdAsset = refuses ? nil : "mirrored-\(saves.count + 1)"
            saves.append(
                Save(
                    fileExtension: fileExtension,
                    capturedAt: capturedAt,
                    latitude: coordinate?.latitude,
                    longitude: coordinate?.longitude,
                    data: data,
                    filedAt: .now,
                    onMainThread: Thread.isMainThread,
                    createdAsset: createdAsset
                )
            )
            return createdAsset
        }
    }
}
