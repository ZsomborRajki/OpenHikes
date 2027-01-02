//
//  CommunityRoutePayload.swift
//  OpenHikes
//
//  The route JSON of a public submission, read as what it is: a file somebody
//  else wrote. It is what a saved hike is made from, and a reviewer approves
//  the hike without ever seeing the file.
//
//  - **Over a budget, the route is refused whole.** Cut to fit, it would be a
//    trail that stops in the middle of nowhere.
//  - **One unusable point is dropped** and the walk is kept, as ``GPXImport``
//    does. A pause on it carries on to the next usable point, so cleaning never
//    joins two walked pieces. With fewer than two points left there is no line,
//    and the route is refused.
//  - **A refusal is an empty route**, as in
//    ``CommunityRouteOutline/decoded(_:)``, and the hiker reads it as
//    ``CommunityFailure/noLongerAvailable``.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

/// Reads the full route off a published submission, and refuses what should not
/// be drawn or saved.
nonisolated enum CommunityRoutePayload {
    /// What one published route may cost.
    ///
    /// The byte cap bounds memory, so it is checked before `Data(contentsOf:)`,
    /// which brings the whole file in at once. The point cap bounds what is
    /// done with the points afterwards. It cannot bound the decode, because
    /// `JSONDecoder` does not stream.
    struct Limits: Sendable, Equatable {
        var maximumAssetBytes: Int
        var maximumPointCount: Int

        /// Sized so that nothing this app can publish is something it then
        /// refuses to open.
        ///
        /// The point cap has to be ``GPXImport/Limits/standard``'s, because an
        /// imported hike is uploaded whole. The byte cap is twice the GPX file
        /// cap, and the same points weigh less as JSON. A day's walk is around
        /// 2 MB.
        static let standard = Self(
            maximumAssetBytes: standardAssetBytes,
            maximumPointCount: GPXImport.Limits.standard.maximumPointCount
        )

        private static let standardAssetBytes = 64 * 1024 * 1024
    }

    /// The route and the places along it, read out of one asset.
    struct Contents: Equatable, Sendable {
        var route: [RouteCoordinate]
        var places: [TrailPlace]

        static let empty = Self(route: [], places: [])
    }

    /// The route in the asset at `url` and the places along it, or
    /// ``Contents/empty`` for a route this app will not draw or save. A refused
    /// route has no places either.
    ///
    /// The size is asked of the file system before the read, where it answers:
    /// a `CKAsset`'s URL points into CloudKit's own cache, which may not.
    static func contents(atAssetURL url: URL, limits: Limits = .standard) -> Contents {
        guard let data = bytes(at: url, upTo: limits.maximumAssetBytes) else { return .empty }
        return contents(from: data, limits: limits)
    }

    private static func bytes(at url: URL, upTo maximum: Int) -> Data? {
        if let reportedSize = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           reportedSize > maximum { return nil }
        return try? Data(contentsOf: url)
    }

    /// The same, from bytes already in hand. The cap is applied again, because
    /// the file system does not answer for every URL's size.
    static func contents(from data: Data, limits: Limits = .standard) -> Contents {
        guard data.count <= limits.maximumAssetBytes,
              let document = try? JSONDecoder().decode(CommunityRouteDocument.self, from: data)
        else { return .empty }
        let route = usable(document.route, limits: limits)
        guard !route.isEmpty else { return .empty }
        return Contents(route: route, places: places(document.places))
    }

    /// The places a stranger's file lists, as this app will keep them, on an
    /// imported file's terms.
    ///
    /// A place off the map is dropped. The list is capped at
    /// ``GPXImport/maximumPlaces``, because every place becomes a record in the
    /// saving hiker's private database, and names and notes are bounded. An
    /// OpenStreetMap element is kept only if Overpass could have answered with
    /// it, and its facts are read again through ``TrailPlaceFact``.
    ///
    /// The cap is spent on the list as it arrived. Of two places with one id
    /// the first on the map is kept, because a photograph names its place by
    /// id.
    static func places(_ raw: [CommunityPlace]) -> [TrailPlace] {
        raw.prefix(GPXImport.maximumPlaces).compactMap(trailPlace).uniqued(on: \.id)
    }

    /// One place as this app will keep it, or `nil` for one off the map.
    private static func trailPlace(_ place: CommunityPlace) -> TrailPlace? {
        guard Mercator.isRepresentable(latitude: place.latitude, longitude: place.longitude)
        else { return nil }
        let osm: TrailPlaceOSM? = {
            guard let type = place.osmElementType, TrailPlaceOSM.elementTypes.contains(type),
                  let id = place.osmElementID, id > 0 else { return nil }
            return TrailPlaceOSM(
                elementType: type,
                elementID: id,
                facts: TrailPlaceFact.facts(in: place.osmTags ?? [:])
            )
        }()
        return TrailPlace(
            latitude: place.latitude,
            longitude: place.longitude,
            name: BoundedText.boundedOrEmpty(place.name, to: .title),
            symbol: place.symbol.flatMap(TrailPlaceSymbol.named),
            note: BoundedText.boundedOrEmpty(place.note, to: .notes),
            osm: osm,
            id: place.id
        )
    }

    /// The pins of ``CommunityPublisher/maximumPhotos`` are about 5 KB.
    static let maximumPinBytes = 1024 * 1024

    /// The photographs' pins in the asset at `url`, or none for a file over
    /// ``maximumPinBytes``.
    ///
    /// A place off the map is emptied, and a time nobody took a photograph at is
    /// `date`. The entry stays, because a pin is matched to its photograph by
    /// index, and a list of another length places none of them.
    static func pins(atAssetURL url: URL, takenOn date: Date) -> [CommunityPhotoPin] {
        guard let data = bytes(at: url, upTo: maximumPinBytes), data.count <= maximumPinBytes,
              let pins = try? JSONDecoder().decode([CommunityPhotoPin].self, from: data)
        else { return [] }
        return pins.map { pin in
            CommunityPhotoPin(
                capturedAt: PlausibleTimestamp.validated(pin.capturedAt) ?? date,
                coordinate: pin.coordinate.flatMap { place in
                    Mercator.isRepresentable(latitude: place.latitude, longitude: place.longitude) ? place : nil
                },
                placeID: pin.placeID
            )
        }
    }

    /// `route` without the points this app cannot use, or an empty array for a
    /// route that is over budget or has no line left in it.
    ///
    /// The budget is spent on the count as it arrived, so nonsense points do
    /// not bring a route under it.
    static func usable(
        _ route: [RouteCoordinate],
        limits: Limits = .standard
    ) -> [RouteCoordinate] {
        guard route.count <= limits.maximumPointCount else { return [] }
        var cleaned: [RouteCoordinate] = []
        cleaned.reserveCapacity(route.count)
        var pendingPause = false
        for point in route {
            pendingPause = pendingPause || point.isPauseBoundary
            guard var usable = usable(point) else { continue }
            if pendingPause { usable.boundary = .paused }
            cleaned.append(usable)
            pendingPause = false
        }
        // The spike rule needs the neighbors, so it runs over the route, after
        // the range check and once the pauses are back: heights in separate
        // walked pieces must never become neighbors.
        let points = PlausibleElevation.despiked(cleaned)
        guard points.count >= 2 else { return [] }
        return points
    }

    /// One point, or `nil` for a position this app cannot project, which
    /// `CLLocationCoordinate2DIsValid` would let through.
    ///
    /// A bad height or time is emptied and does not cost the point.
    /// `JSONDecoder` as used above already refuses a value that is not finite,
    /// but another caller can hand one in.
    private static func usable(_ point: RouteCoordinate) -> RouteCoordinate? {
        guard Mercator.isRepresentable(latitude: point.latitude, longitude: point.longitude)
        else { return nil }
        var usable = point
        usable.elevation = PlausibleElevation.validated(point.elevation)
        usable.timestamp = PlausibleTimestamp.validated(point.timestamp)
        return usable
    }
}
