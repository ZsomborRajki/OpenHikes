//
//  PhotoLibraryMirrorTests.swift
//  OpenHikesTests
//
//  The opt-in second copy ``HikePhotoImport`` hands the photo library. It has to
//  leave with when and where the photograph was taken, or it sorts under the
//  moment it was filed and appears nowhere in Places.
//
//  Through ``PhotoLibraryWriting`` rather than PhotoKit, whose add-only prompt
//  no test can answer.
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
    /// Firmly in the past: a `.now` fixture would hide a copy dated by when it
    /// was filed.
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

    /// The camera's frame goes through an overload of its own, which has to
    /// pass the writer on.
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

    /// A mirror that happened anyway would show here as a second commit, the one
    /// that links the photograph to its copy.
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

    /// ``HikePhoto`` is what the gallery and the map read, so the copy agrees
    /// with it and not with the arguments passed alongside.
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

    /// PhotoKit's first use waits on a daemon, and it runs its change block on a
    /// queue of its own, where a block written in a main-actor body traps.
    ///
    /// The stub does not declare `@concurrent`, so what this asserts is that the
    /// protocol's requirement moves the call off the main actor.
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

/// Records what it was asked to file, and files nothing. The coordinate is two
/// optional `Double`s because `CLLocationCoordinate2D` is not `Equatable`.
nonisolated final class StubPhotoLibraryWriter: PhotoLibraryWriting {
    struct Save: Sendable {
        let fileExtension: String
        let capturedAt: Date
        let latitude: Double?
        let longitude: Double?
        let data: Data
        var byteCount: Int { data.count }
        /// When the library was asked, which is what a copy with no creation
        /// date is dated by.
        let filedAt: Date
        /// Recorded rather than asserted here, so that a failure names the
        /// executor instead of trapping inside a stub.
        let onMainThread: Bool
        /// The asset this save answered with, `nil` for a refusal.
        let createdAsset: String?
    }

    /// A plain array, because the testing macros cannot capture the
    /// non-copyable `Mutex` in a condition.
    var saves: [Save] { recorded.withLock { $0 } }

    private let recorded = Mutex<[Save]>([])
    private let refuses: Bool
    private let afterCreation: (@MainActor @Sendable (String) async -> Void)?

    /// - Parameter refuses: answers every save as a refused permission would,
    ///   with no asset created.
    init(
        refuses: Bool = false,
        afterCreation: (@MainActor @Sendable (String) async -> Void)? = nil
    ) {
        self.refuses = refuses
        self.afterCreation = afterCreation
    }

    // Without `@concurrent`, unlike the requirement it witnesses: with it the
    // stub would hop off the main actor by itself, and
    // `mirroringStaysOffTheMainActor` would pass whatever the protocol said.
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

    /// Apart from `save` because `Thread.isMainThread` is unavailable from an
    /// asynchronous context.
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
