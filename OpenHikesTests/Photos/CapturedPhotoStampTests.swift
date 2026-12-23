//
//  CapturedPhotoStampTests.swift
//  OpenHikesTests
//
//  A photograph the app takes carries its time and its place in the stored
//  file, and so does everything that hands that file on. What is published to
//  other people carries neither.
//

import CoreLocation
import CoreTransferable
import Foundation
import ImageIO
@testable import OpenHikes
import OpenHikesData
import RealModule
import Synchronization
import Testing
import UIKit
import UniformTypeIdentifiers

@Suite("Captured photo stamp")
struct CapturedPhotoStampTests {
    /// Southern and western, so a dropped hemisphere shows.
    private static let spot = CLLocationCoordinate2D(latitude: -33.87, longitude: -70.65)
    /// Fixed, and in the past, so it is not the moment of the import.
    private static let shutter = Date(timeIntervalSince1970: 1_750_000_000)
    /// EXIF keeps a coordinate in rationals.
    private static let coordinateTolerance = 0.0001

    @Test("a capture's file in the store carries its shutter time and its pin's place")
    func storedFileCarriesTimeAndPlace() async throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let photo = try await capture(for: Fixture.hike(in: context), in: sandbox)

        let data = try Data(contentsOf: sandbox.store.url(for: photo))
        try expectStamp(in: data)
        #expect(photo.capturedAt == Self.shutter)
        #expect(photo.coordinate?.latitude == Self.spot.latitude)
        #expect(photo.coordinate?.longitude == Self.spot.longitude)
    }

    @Test("a capture with no coordinate gets its time and no place")
    func captureWithoutACoordinate() async throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let photo = try await capture(for: Fixture.hike(in: context), in: sandbox, at: nil)

        let read = Stamped(try Data(contentsOf: sandbox.store.url(for: photo)))
        #expect(read.capturedAt == Self.shutter)
        #expect(read.properties[kCGImagePropertyGPSDictionary] == nil)
        #expect(photo.coordinate == nil)
    }

    @Test("a capture the camera did not date is stamped with the time its row has")
    func undatedCaptureAgreesWithItsRow() async throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let photo = try #require(
            await HikePhotoImport.add(
                captured: CapturedFrame(image: try Self.image()),
                to: Fixture.hike(in: context),
                coordinate: Self.spot,
                mirroredBy: nil,
                capturedAt: Self.shutter,
                store: sandbox.store
            )
        )

        #expect(photo.capturedAt == Self.shutter)
        try expectStamp(in: Data(contentsOf: sandbox.store.url(for: photo)))
    }

    @Test("a capture whose stamp fails is kept as it was encoded, and still mirrored")
    func failedStampKeepsThePhotograph() async throws {
        let sandbox = PhotoStoreSandbox()
        let writer = StubPhotoLibraryWriter()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let encoded = Mutex<Data?>(nil)

        let photo = try #require(
            await HikePhotoImport.add(
                captured: CapturedFrame(image: try Self.image(), capturedAt: Self.shutter),
                to: hike,
                coordinate: Self.spot,
                mirroredBy: writer,
                store: sandbox.store,
                stamp: { data, _, _ in
                    encoded.withLock { $0 = data }
                    return nil
                }
            )
        )

        let plain = try #require(encoded.withLock { $0 })
        #expect(try Data(contentsOf: sandbox.store.url(for: photo)) == plain)
        #expect(hike.photos.map(\.id) == [photo.id])
        // The asset's own date and place are what is left of the two.
        let saved = try #require(writer.saves.first)
        #expect(saved.data == plain)
        #expect(saved.capturedAt == Self.shutter)
        #expect(saved.latitude == Self.spot.latitude)
        #expect(saved.longitude == Self.spot.longitude)
    }

    @Test("the frame is encoded and stamped off the main actor")
    func stampRunsOffTheMainActor() async throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let threads = Mutex<[Bool]>([])

        _ = await HikePhotoImport.add(
            captured: CapturedFrame(image: try Self.image(), capturedAt: Self.shutter),
            to: Fixture.hike(in: context),
            coordinate: nil,
            mirroredBy: nil,
            store: sandbox.store,
            stamp: { data, _, _ in
                threads.withLock { $0.append(pthread_main_np() != 0) }
                return data
            }
        )

        #expect(threads.withLock { $0 } == [false], "stamped once, and not on the main thread")
    }

    // MARK: - What hands the file on

    @Test("the copy for the photo library is the stamped file")
    func libraryCopyCarriesTimeAndPlace() async throws {
        let sandbox = PhotoStoreSandbox()
        let writer = StubPhotoLibraryWriter()
        let context = try Fixture.modelContext()
        let photo = try await capture(for: Fixture.hike(in: context), in: sandbox, mirroredBy: writer)

        let saved = try #require(writer.saves.first)
        try expectStamp(in: saved.data)
        #expect(try Data(contentsOf: sandbox.store.url(for: photo)) == saved.data)
    }

    @Test("the shared file carries the time and the place")
    func sharedFileCarriesTimeAndPlace() async throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let photo = try await capture(for: Fixture.hike(in: context), in: sandbox)
        let file = HikePhotoFile(source: sandbox.store.url(for: photo), suggestedName: "Thumsee-1.jpeg")

        let shared = try await file.exported(as: .image)

        try expectStamp(in: shared)
    }

    @Test("the photograph in a hike's archive carries the time and the place")
    func archivedFileCarriesTimeAndPlace() async throws {
        let sandbox = PhotoStoreSandbox()
        let output = Scratch.path()
        defer { try? FileManager.default.removeItem(at: output) }
        let context = try Fixture.modelContext()
        let photo = try await capture(for: Fixture.hike(in: context), in: sandbox)
        let archive = HikeArchive(
            track: GPXExport.Track(
                name: "Thumsee",
                trackDescription: nil,
                author: nil,
                keywords: nil,
                date: Self.shutter,
                route: Fixture.ridgeRoute
            ),
            photographs: [
                HikeArchive.Photograph(
                    files: HikePhotoStore.PhotoFiles(photo),
                    fileName: "photo-1.jpeg",
                    coordinate: photo.coordinate,
                    capturedAt: photo.capturedAt
                ),
            ]
        )

        let store = sandbox.store
        let root = try await offMain { try HikeArchive.stage(archive, in: output, store: store) }

        try expectStamp(
            in: Data(contentsOf: root.appending(path: "\(HikeArchive.photoDirectoryName)/photo-1.jpeg"))
        )
    }

    /// The upload is read while it is in flight, because the publisher deletes
    /// it afterwards.
    @Test("a published capture carries no time and no place in its file")
    func publishedFileCarriesNeither() async throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let photo = try await capture(for: hike, in: sandbox)
        try expectStamp(in: Data(contentsOf: sandbox.store.url(for: photo)))
        let transport = StubCommunityTransport()
        let uploads = Mutex<[Data]>([])
        transport.beforeSubmissionReturns = { draft in
            let files = draft.photoFileURLs.compactMap { try? Data(contentsOf: $0) }
            uploads.withLock { $0 = files }
        }

        let outcome = await CommunityPublisher.share(
            hike,
            authorName: "Anna",
            transport: transport,
            store: sandbox.store
        )

        #expect(outcome == .submitted)
        let uploaded = uploads.withLock { $0 }
        #expect(uploaded.count == 1)
        let read = Stamped(try #require(uploaded.first))
        #expect(read.isImage)
        #expect(read.properties[kCGImagePropertyGPSDictionary] == nil)
        for key in [
            kCGImagePropertyExifDateTimeOriginal,
            kCGImagePropertyExifDateTimeDigitized,
            kCGImagePropertyExifOffsetTimeOriginal,
            kCGImagePropertyExifOffsetTimeDigitized,
        ] {
            #expect(read.exif[key] == nil, "\(key)")
        }
        #expect(read.tiff[kCGImagePropertyTIFFDateTime] == nil)
    }

    // MARK: - Fixtures

    /// What ImageIO reads back out of a file's bytes.
    private struct Stamped {
        let properties: [CFString: Any]

        var isImage: Bool { properties[kCGImagePropertyPixelWidth] != nil }
        var gps: [CFString: Any] { properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:] }
        var exif: [CFString: Any] { properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:] }
        var tiff: [CFString: Any] { properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:] }
        /// Read with the offset written beside it, so the machine's own zone
        /// does not enter.
        var capturedAt: Date? {
            guard let time = exif[kCGImagePropertyExifDateTimeOriginal] as? String,
                  let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String
            else { return nil }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssxxx"
            return formatter.date(from: time + offset)
        }

        init(_ data: Data) {
            properties = CGImageSourceCreateWithData(data as CFData, nil)
                .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        }
    }

    private func expectStamp(
        in data: Data,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let read = Stamped(data)
        #expect(read.capturedAt == Self.shutter, sourceLocation: sourceLocation)
        let gps = read.gps
        let latitude = try #require(gps[kCGImagePropertyGPSLatitude] as? Double, sourceLocation: sourceLocation)
        let longitude = try #require(gps[kCGImagePropertyGPSLongitude] as? Double, sourceLocation: sourceLocation)
        #expect(
            latitude.isApproximatelyEqual(
                to: abs(Self.spot.latitude),
                absoluteTolerance: Self.coordinateTolerance
            ),
            sourceLocation: sourceLocation
        )
        #expect(
            longitude.isApproximatelyEqual(
                to: abs(Self.spot.longitude),
                absoluteTolerance: Self.coordinateTolerance
            ),
            sourceLocation: sourceLocation
        )
        #expect(gps[kCGImagePropertyGPSLatitudeRef] as? String == "S", sourceLocation: sourceLocation)
        #expect(gps[kCGImagePropertyGPSLongitudeRef] as? String == "W", sourceLocation: sourceLocation)
    }

    private func capture(
        for hike: Hike,
        in sandbox: PhotoStoreSandbox,
        at coordinate: CLLocationCoordinate2D? = Self.spot,
        mirroredBy writer: (any PhotoLibraryWriting)? = nil
    ) async throws -> HikePhoto {
        try #require(
            await HikePhotoImport.add(
                captured: CapturedFrame(image: try Self.image(), capturedAt: Self.shutter),
                to: hike,
                coordinate: coordinate,
                mirroredBy: writer,
                store: sandbox.store
            )
        )
    }

    private static func image() throws -> PhotoImage {
        try #require(PhotoImage(data: PhotoDiscoveryFixture.sampleImageData()))
    }
}
