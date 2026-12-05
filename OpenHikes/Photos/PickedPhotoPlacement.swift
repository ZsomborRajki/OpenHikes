//
//  PickedPhotoPlacement.swift
//  OpenHikes
//
//  Where on the trail a photograph handed over by the system picker belongs.
//
//  The picker used to pin everything it was given to the elevation graph's
//  selection, on the argument that importing is a "these belong to this walk"
//  gesture with no per-photo position to be had. There is one, and it is the
//  one "Find Photos of This Hike" already uses: the picture carries the second
//  it was taken and, usually, the place, and the walk carries a position for
//  nearly every second it lasted. So a picked photo is put through the same
//  ``HikePhotoSearchPlan`` a library scan is, and lands where a scan would
//  have put it.
//
//  Where the clock cannot speak — a picture with no capture time in it, one
//  taken on another day, a trail that has never been walked with this app —
//  the camera's own position still can. A photograph the hiker picked by hand
//  whose GPS is on this route is a photograph of this trail, whenever it was
//  taken, and it is snapped onto the route where the camera was. This is the
//  one place the picker is deliberately looser than the scan: the scan's time
//  window is what stops it offering every picture ever taken near the trail,
//  and a hand-picked photo needs no such protection.
//
//  The graph selection is the fallback for what is left: a picture with no
//  usable position — location off for the camera, a screenshot, the picker's
//  *Location* option turned off — or one the camera put somewhere the trail
//  never goes. Those are the cases where the hiker's own pointing is the best
//  evidence there is.
//
//  What the photo says about itself is read out of its bytes rather than its
//  library record. The picker runs out of process and costs no photo-library
//  permission, and asking `PHAsset` for a creation date and a location would
//  bring the prompt back for a gesture that has never needed one. The EXIF
//  block is the same two facts, and it travels with the data the picker
//  already handed over.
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
    /// Where the camera was, or `nil` — location off for the camera, a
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

    /// Reads the capture time and the GPS block out of image bytes.
    ///
    /// Only the properties are parsed — no pixel is decoded — but it is still
    /// a walk through a file that can be tens of megabytes, so it stays off
    /// the main thread like every other ImageIO read in this app.
    ///
    /// - Parameter timeZone: The zone a capture time is read in when the file
    ///   does not say. EXIF's `DateTimeOriginal` is wall-clock with no zone;
    ///   every iPhone since iOS 13 writes `OffsetTimeOriginal` beside it, and
    ///   that wins whenever it is there.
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
        let zone = (exif?[kCGImagePropertyExifOffsetTimeOriginal as String] as? String)
            .flatMap(PhotoCaptureDate.zone(fromOffset:)) ?? timeZone
        self.init(
            capturedAt: CameraCaptureMetadata.capturedAt(in: properties, timeZone: zone),
            coordinate: Self.coordinate(
                in: properties[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]
            )
        )
    }

    /// Unsigned magnitudes and a hemisphere beside each — the only form EXIF
    /// has for a coordinate, and the one ``PhotoMetadataStamp`` writes.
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

/// Where a picked photo is pinned, when it is said to have been taken, and on
/// what evidence.
nonisolated struct PickedPhotoPlacement: Equatable, Sendable {
    let latitude: Double?
    let longitude: Double?
    let capturedAt: Date
    /// `nil` for the graph-selection fallback, which is the app's own answer
    /// and needs no explaining — see ``PhotoMatchEvidence``.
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
    ///   - plan: The hike's search plan, or `nil` when the photo is being
    ///     filed under a place — a place's own screen is a statement of where
    ///     the picture belongs, and the place is where it is pinned.
    ///   - fallback: The graph selection at the moment the picker closed.
    ///   - now: The capture time of a photograph that carries none, which is
    ///     what the picker path has always dated it by.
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
                       // Identity plays no part in a single-asset match; the
                       // picker's own identifier travels separately.
                       localIdentifier: "picked",
                       createdAt: takenAt,
                       coordinate: metadata.coordinate
                   ),
               ]
           ).first {
            return Self(coordinate: match.coordinate, capturedAt: dated, evidence: match.evidence)
        }
        // No clock to place it by, but a position on this trail: projected
        // onto the line where the camera was. Onto the line, not its nearest
        // vertex, for the reason a scan's own `.place` is (see
        // ``RecordedRouteLegs``): this tier is mostly for trails that were
        // imported or drawn, whose points can be a straight half-kilometre
        // apart — far enough that a camera standing on the trail between two
        // of them would be refused as off it.
        //
        // The pin is the projection's own coordinate, never one read back
        // from its distance: a piece a recording resumed on without moving
        // has the distance of the fix before the pause, and that read put the
        // pin a drive away from the camera (#1334). Nothing is preferred, so
        // the tie goes as the plain search's does, but within this tier's own
        // radius rather than the follow's narrower one: a camera 85 m from
        // one leg is not answered 102 m off by another nearer the start, and
        // refused (#1971).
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
    ///   - plan: What the selection is placed against: built once by the
    ///     caller, with its profile and off the main actor — see
    ///     ``PickedPhotoWork/plan(from:)`` — because both are route-sized
    ///     work, and `nil` for a photo filed under a place. Asked about here,
    ///     once this photograph is placed and on disk, and replaced if the hike
    ///     has moved on from it: the photograph is placed and written again on
    ///     the new one, and the next photograph starts from it.
    ///   - fallback: The anchor in force when the picker closed. It stays
    ///     whatever happens to `plan`: it is where the hiker pointed, not
    ///     something worked out from the line, and a line edited since leaves
    ///     every pin already on the hike where it stands too.
    ///   - work: Replaced only by a suite that watches where the placement
    ///     runs.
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
        // The look comes last, once the photograph is placed and written, so
        // a line landing in either is one it finds (#1280). Each further pass
        // follows a look that found the line had moved, and a line that has
        // not moved reads as itself, so the passes end once lines stop
        // landing.
        var photo: HikePhoto?
        var moved = false
        repeat {
            let placedOn = plan
            // The read and the placement in one hop: awaiting the read alone
            // brought the placement back here, and its positional tier can
            // project the camera onto the whole route.
            let placement = await work.placement(of: data, plan: placedOn, fallback: fallback)
            moved = false
            photo = await add(
                data,
                to: hike,
                coordinate: placement.coordinate,
                // Never mirrored: the picture is already in the library.
                savesToPhotoLibrary: false,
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
