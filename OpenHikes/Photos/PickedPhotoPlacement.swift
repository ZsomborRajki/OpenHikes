//
//  PickedPhotoPlacement.swift
//  OpenHikes
//
//  Where on the trail a photograph handed over by the system picker belongs, in
//  three tiers:
//
//  - By its clock, through the ``HikePhotoSearchPlan`` a library scan uses, so
//    it lands where a scan would have put it.
//  - By the camera's own position, snapped onto the route, whenever it was
//    taken. Looser than the scan, whose time window keeps it from offering
//    every picture ever taken near the trail: this one the hiker picked by
//    hand.
//  - At the elevation graph's selection, for a picture with no usable position,
//    or one away from the trail.
//
//  Its time and position are read from its bytes, because asking `PHAsset`
//  would bring up a permission prompt the picker does not need.
//

import CoreLocation
import Foundation
import ImageIO
import OpenHikesData
import SwiftData

/// The two facts a picked photograph carries about itself.
nonisolated struct PickedPhotoMetadata: Equatable, Sendable {
    /// When the shutter fired, or `nil` when the file says nothing readable.
    let capturedAt: Date?
    /// Where the camera was, or `nil`: location off for the camera, a
    /// screenshot, or the picker's own *Location* option turned off.
    let latitude: Double?
    let longitude: Double?

    static let empty = Self(capturedAt: nil, coordinate: nil)

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        let candidate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(candidate) ? candidate : nil
    }

    init(capturedAt: Date?, coordinate: CLLocationCoordinate2D?) {
        self.capturedAt = capturedAt
        latitude = coordinate?.latitude
        longitude = coordinate?.longitude
    }

    /// Reads the capture time and the GPS block out of image bytes. No pixel is
    /// decoded, but the file can be tens of megabytes, so it stays off the main
    /// thread.
    ///
    /// - Parameter timeZone: The zone a capture time is read in when the file
    ///   does not say. `DateTimeOriginal` is wall-clock with no zone, and an
    ///   iPhone writes `OffsetTimeOriginal` beside it, which wins. Without one,
    ///   the GPS block's clock, which is UTC, can still tell.
    static func read(_ data: Data, timeZone: TimeZone = .current) -> Self {
        assertOffMainThread("Reading a picked photo's metadata must stay off the main thread")
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else { return .empty }
        return Self(properties: properties, timeZone: timeZone)
    }

    init(properties: [String: Any], timeZone: TimeZone = .current) {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]
        let zone = (exif?[kCGImagePropertyExifOffsetTimeOriginal as String] as? String)
            .flatMap(PhotoCaptureDate.zone(fromOffset:))
            ?? Self.zone(ofWallClockIn: properties, gps: gps)
            ?? timeZone
        self.init(
            capturedAt: CameraCaptureMetadata.capturedAt(in: properties, timeZone: zone),
            coordinate: Self.coordinate(in: gps)
        )
    }

    /// The zone the camera's clock was set to, by the GPS block's.
    private static func zone(ofWallClockIn properties: [String: Any], gps: [String: Any]) -> TimeZone? {
        guard let day = gps[kCGImagePropertyGPSDateStamp as String] as? String,
              let time = gps[kCGImagePropertyGPSTimeStamp as String] as? String,
              let utc = CameraCaptureMetadata.date(from: "\(day) \(time)", in: .gmt),
              let wallClock = CameraCaptureMetadata.capturedAt(in: properties, timeZone: .gmt)
        else { return nil }
        return PhotoCaptureDate.zone(ofWallClock: wallClock, at: utc)
    }

    /// Unsigned magnitudes and a hemisphere beside each, as
    /// ``PhotoMetadataStamp`` writes them.
    private static func coordinate(in gps: [String: Any]) -> CLLocationCoordinate2D? {
        guard let northing = gps[kCGImagePropertyGPSLatitude as String] as? Double,
              let easting = gps[kCGImagePropertyGPSLongitude as String] as? Double
        else { return nil }
        let south = (gps[kCGImagePropertyGPSLatitudeRef as String] as? String) == "S"
        let west = (gps[kCGImagePropertyGPSLongitudeRef as String] as? String) == "W"
        let read = CLLocationCoordinate2D(
            latitude: south ? -abs(northing) : abs(northing),
            longitude: west ? -abs(easting) : abs(easting)
        )
        return CLLocationCoordinate2DIsValid(read) ? read : nil
    }
}

/// Where a picked photo is pinned, when it was taken, and on what evidence.
nonisolated struct PickedPhotoPlacement: Equatable, Sendable {
    let latitude: Double?
    let longitude: Double?
    let capturedAt: Date
    /// `nil` for the graph-selection fallback — see ``PhotoMatchEvidence``.
    let evidence: PhotoMatchEvidence?

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init(coordinate: CLLocationCoordinate2D?, capturedAt: Date, evidence: PhotoMatchEvidence?) {
        latitude = coordinate?.latitude
        longitude = coordinate?.longitude
        self.capturedAt = capturedAt
        self.evidence = evidence
    }

    /// The rules in this file's header, applied to one photograph.
    ///
    /// - Parameters:
    ///   - plan: The hike's search plan, or `nil` for a photo filed under a place,
    ///     which is where it is pinned.
    ///   - fallback: The graph selection at the moment the picker closed.
    ///   - now: The capture time of a photograph that carries none.
    static func resolve(
        _ metadata: PickedPhotoMetadata,
        plan: HikePhotoSearchPlan?,
        fallback: CLLocationCoordinate2D?,
        now: Date = .now
    ) -> Self {
        let dated = metadata.capturedAt ?? now
        if let plan, let takenAt = metadata.capturedAt,
           let match = plan.matches(
               assets: [
                   PhotoLibraryAsset(
                       // Identity plays no part in a single-asset match.
                       localIdentifier: "picked",
                       createdAt: takenAt,
                       coordinate: metadata.coordinate
                   ),
               ]
           ).first {
            return Self(coordinate: match.coordinate, capturedAt: dated, evidence: match.evidence)
        }
        // By position. Projected onto the line, not its nearest vertex: an
        // imported or drawn trail's points can be half a kilometer apart, and a
        // camera between two of them would be refused as off the trail.
        //
        // The pin is the projection's own coordinate, never one read back from
        // its distance — see ``PhotoTrailAnchor``. The radius is this tier's
        // own rather than the follow's narrower one, or a camera 85 m from one
        // leg is answered by another leg 102 m away, and refused.
        if let plan, let camera = metadata.coordinate {
            let profile = plan.profile ?? RouteProfile(route: plan.route)
            if let nearest = profile.nearestPoint(
                to: camera,
                matchRadius: LibraryPhotoMatcher.maximumOffRouteMeters,
                preferring: { _ in false }
            ),
               nearest.offRouteMeters <= LibraryPhotoMatcher.maximumOffRouteMeters {
                return Self(coordinate: nearest.coordinate, capturedAt: dated, evidence: .place)
            }
        }
        return Self(coordinate: fallback, capturedAt: dated, evidence: nil)
    }
}

extension HikePhotoImport {
    /// Stores one photograph from the picker, pinned where
    /// ``PickedPhotoPlacement`` says it belongs.
    ///
    /// - Parameters:
    ///   - plan: What the selection is placed against, built once by the caller
    ///     (``PickedPhotoWork/plan(from:)``), or `nil` for a photo filed under a
    ///     place. Replaced here if the hike has moved on from it, for the next
    ///     photograph too.
    ///   - fallback: The anchor in force when the picker closed. It is where the
    ///     hiker pointed, so an edited line does not change it.
    ///   - work: Replaced only by a suite that watches where the placement runs.
    @MainActor
    static func addPicked(
        _ data: Data,
        to hike: Hike,
        plan: inout HikePhotoSearchPlan?,
        fallback: CLLocationCoordinate2D?,
        assetLocalIdentifier: String?,
        placeID: UUID? = nil,
        store: HikePhotoStore = .shared,
        work: PickedPhotoWork = .standard,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> HikePhoto? {
        // The look comes last, so a line landing while the photograph is placed
        // or written is one it finds. The passes end once lines stop landing.
        var photo: HikePhoto?
        var moved = false
        repeat {
            let placedOn = plan
            // The read and the placement in one hop: the placement can project
            // the camera onto the whole route, and awaiting the read alone
            // would bring it back here.
            let placement = await work.placement(of: data, plan: placedOn, fallback: fallback)
            moved = false
            photo = await add(
                data,
                to: hike,
                coordinate: placement.coordinate,
                capturedAt: placement.capturedAt,
                assetLocalIdentifier: assetLocalIdentifier,
                matchEvidence: placement.evidence,
                placeID: placeID,
                pinStillHolds: {
                    guard let placedOn, hike.isAttached else { return true }
                    plan = await work.current(placedOn, of: HikePhotoSearchPlan.SourceRead(hike))
                    moved = plan?.fingerprint != placedOn.fingerprint
                    return !moved
                },
                store: store,
                save: save
            )
        } while moved
        return photo
    }
}
