//
//  PickedPhotoMetadataTests.swift
//  OpenHikesTests
//
//  What a photograph from the system picker says about itself, read out of
//  its own bytes.
//
//  The inputs are written by ``PhotoMetadataStamp`` — the app's own EXIF
//  writer — so the two halves are checked against each other: a reader that
//  dropped a hemisphere or read the wall clock in the wrong zone would put a
//  picture on the wrong side of the world or hours along the walk, and the
//  round trip is what catches it.
//

import CoreLocation
import Foundation
import ImageIO
@testable import OpenHikes
import RealModule
import Testing
import UIKit
import UniformTypeIdentifiers

@Suite("Picked photo metadata")
struct PickedPhotoMetadataTests {
    nonisolated private static let capturedAt = Date(timeIntervalSince1970: 1_750_000_000)
    /// Southern and western, so the hemisphere references have something to
    /// be wrong about.
    nonisolated private static let southWest = CLLocationCoordinate2D(latitude: -33.87, longitude: -70.65)
    /// EXIF stores degrees, minutes and seconds as rationals; eleven metres of
    /// slack, against an error of whole degrees for a dropped sign.
    nonisolated private static let coordinateTolerance = 0.0001

    /// Written in one zone and read in another, as a photo that reached a
    /// second device is: with both in one zone, a missing offset cannot show.
    @Test(
        "a stamped time is the same moment in any zone",
        arguments: ["Asia/Kathmandu", "America/Santiago", "America/St_Johns", "UTC"]
    )
    func readsTimeInAnotherZone(writtenIn identifier: String) async throws {
        let writer = try #require(TimeZone(identifier: identifier))
        let reader = try #require(TimeZone(identifier: "Pacific/Kiritimati"))
        let metadata = try await offMain {
            let stamped = try #require(
                PhotoMetadataStamp.stamped(
                    SamplePhoto.jpeg,
                    capturedAt: Self.capturedAt,
                    coordinate: nil,
                    timeZone: writer
                )
            )
            return PickedPhotoMetadata.read(stamped, timeZone: reader)
        }

        #expect(metadata.capturedAt == Self.capturedAt)
    }

    @Test("a stamped time and place are read back as written")
    func readsTimeAndPlace() async throws {
        let metadata = try await offMain {
            let stamped = try #require(
                PhotoMetadataStamp.stamped(SamplePhoto.jpeg, capturedAt: Self.capturedAt, coordinate: Self.southWest)
            )
            return PickedPhotoMetadata.read(stamped)
        }

        #expect(metadata.capturedAt == Self.capturedAt)
        let coordinate = try #require(metadata.coordinate)
        #expect(
            coordinate.latitude.isApproximatelyEqual(
                to: Self.southWest.latitude,
                absoluteTolerance: Self.coordinateTolerance
            )
        )
        #expect(
            coordinate.longitude.isApproximatelyEqual(
                to: Self.southWest.longitude,
                absoluteTolerance: Self.coordinateTolerance
            )
        )
    }

    /// Location off for the camera, or stripped by the picker's own option:
    /// the time is still there and the place is honestly absent.
    @Test("a photo with no GPS block has a time and no place")
    func timeWithoutPlace() async throws {
        let metadata = try await offMain {
            let stamped = try #require(
                PhotoMetadataStamp.stamped(SamplePhoto.jpeg, capturedAt: Self.capturedAt, coordinate: nil)
            )
            return PickedPhotoMetadata.read(stamped)
        }

        #expect(metadata.capturedAt == Self.capturedAt)
        #expect(metadata.coordinate == nil)
    }

    @Test("an image with no metadata says nothing")
    func bareImageSaysNothing() async {
        let metadata = await offMain { PickedPhotoMetadata.read(SamplePhoto.jpeg) }

        #expect(metadata == .empty)
    }

    @Test("bytes that are not an image say nothing")
    func nonImageSaysNothing() async {
        let metadata = await offMain { PickedPhotoMetadata.read(Data("not an image".utf8)) }

        #expect(metadata == .empty)
    }

    /// The wall clock is only a moment once it has a zone. A photograph taken
    /// in Chile and picked in Budapest is read in Chile's, because the file
    /// says so — not in the device's, which would move it five hours along a
    /// walk.
    @Test("the file's own offset wins over the device's zone")
    func offsetTimeOriginalWins() throws {
        let budapest = try #require(TimeZone(identifier: "Europe/Budapest"))
        let properties: [String: Any] = [
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2025:06:15 10:00:00",
                kCGImagePropertyExifOffsetTimeOriginal as String: "-04:00",
            ],
        ]

        let metadata = PickedPhotoMetadata(properties: properties, timeZone: budapest)

        let expected = try #require(
            ISO8601DateFormatter().date(from: "2025-06-15T14:00:00Z")
        )
        #expect(metadata.capturedAt == expected)
    }

    @Test("without an offset the wall clock is read in the zone given")
    func wallClockReadInGivenZone() throws {
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let properties: [String: Any] = [
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2025:06:15 10:00:00",
            ],
        ]

        let metadata = PickedPhotoMetadata(properties: properties, timeZone: utc)

        let expected = try #require(
            ISO8601DateFormatter().date(from: "2025-06-15T10:00:00Z")
        )
        #expect(metadata.capturedAt == expected)
    }

    /// EXIF spells an offset `±HH:MM` and nothing else. A broken one used to
    /// lose its bad field and be read from the rest — `+02:xx:30` as two and
    /// a half hours. Like one wider than any zone's, it now leaves the wall
    /// clock in the zone given.
    @Test(
        "an offset that is not a real ±HH:MM leaves the wall clock in the zone given",
        arguments: ["+02:xx:30", "+2:30", "+0230", "+15:00", "-18:00"]
    )
    func unreadableOffsetIsIgnored(offset: String) throws {
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let properties: [String: Any] = [
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2025:06:15 10:00:00",
                kCGImagePropertyExifOffsetTimeOriginal as String: offset,
            ],
        ]

        let metadata = PickedPhotoMetadata(properties: properties, timeZone: utc)

        let expected = try #require(
            ISO8601DateFormatter().date(from: "2025-06-15T10:00:00Z")
        )
        #expect(metadata.capturedAt == expected)
    }

    /// A wall clock of 10:00 on 15 June 2025 with no offset beside it, read by
    /// a phone in Berlin, where that is 08:00 UTC.
    private static func metadata(gpsClock: String, day: String = "2025:06:15") throws -> PickedPhotoMetadata {
        PickedPhotoMetadata(
            properties: [
                kCGImagePropertyExifDictionary as String: [
                    kCGImagePropertyExifDateTimeOriginal as String: "2025:06:15 10:00:00",
                ],
                kCGImagePropertyGPSDictionary as String: [
                    kCGImagePropertyGPSDateStamp as String: day,
                    kCGImagePropertyGPSTimeStamp as String: gpsClock,
                ],
            ],
            timeZone: try #require(TimeZone(identifier: "Europe/Berlin"))
        )
    }

    private static func utc(_ text: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: text))
    }

    /// The fix is a few seconds older or newer than the shutter.
    @Test(
        "without an offset the GPS clock says which zone the wall clock was in",
        arguments: [
            ("2025:06:15", "09:00:12", "2025-06-15T09:00:00Z"),
            ("2025:06:15", "08:59:40", "2025-06-15T09:00:00Z"),
            ("2025:06:15", "04:15:03", "2025-06-15T04:15:00Z"),
            ("2025:06:14", "22:00:00", "2025-06-14T22:00:00Z"),
        ]
    )
    func gpsClockNamesTheZone(day: String, clock: String, expected: String) throws {
        let metadata = try Self.metadata(gpsClock: clock, day: day)

        #expect(metadata.capturedAt == (try Self.utc(expected)))
    }

    /// Forty minutes is no zone's distance from anything, and half an hour is
    /// one nobody keeps beside Berlin's two hours.
    @Test(
        "a GPS clock that is not the shutter's leaves the wall clock in the zone given",
        arguments: [
            ("2025:06:15", "07:20:00"),
            ("2025:06:15", "07:30:00"),
            ("2025:06:13", "09:00:00"),
            ("", "09:00:00"),
        ]
    )
    func olderGPSClockIsIgnored(day: String, clock: String) throws {
        let metadata = try Self.metadata(gpsClock: clock, day: day)

        #expect(metadata.capturedAt == (try Self.utc("2025-06-15T08:00:00Z")))
    }

    /// In the spelling ImageIO gives a file's own GPS block.
    @Test("the GPS clock is read out of a file's bytes")
    func gpsClockIsReadFromAFile() async throws {
        let berlin = try #require(TimeZone(identifier: "Europe/Berlin"))
        let metadata = try await offMain {
            let image = try #require(SamplePhoto.image().cgImage)
            let data = NSMutableData()
            let destination = try #require(
                CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
            )
            CGImageDestinationAddImage(destination, image, [
                kCGImagePropertyExifDictionary: [
                    kCGImagePropertyExifDateTimeOriginal: "2025:06:15 10:00:00",
                ],
                kCGImagePropertyGPSDictionary: [
                    kCGImagePropertyGPSDateStamp: "2025:06:15",
                    kCGImagePropertyGPSTimeStamp: "09:00:12",
                ],
            ] as CFDictionary)
            try #require(CGImageDestinationFinalize(destination))
            return PickedPhotoMetadata.read(data as Data, timeZone: berlin)
        }

        #expect(metadata.capturedAt == (try Self.utc("2025-06-15T09:00:00Z")))
    }
}
