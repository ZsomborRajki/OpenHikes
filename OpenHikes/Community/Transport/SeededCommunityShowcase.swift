//
//  SeededCommunityShowcase.swift
//  OpenHikes
//
//  The nearby list the App Store frame of the Community tab is made of, behind
//  `--ui-test-community=showcase`. The other scenarios are shaped for the
//  suites that assert on them, and look like test data on a real map.
//
//  Everything here follows a line mapped on the ground around the Königssee,
//  bundled as GPX in `SimulatedLocations/` with the ODbL notice and left out of
//  a Release build:
//
//  - **Two published walks** by the seeded transport's two invented hikers.
//    *Kührointalm and Back* is the opening of the hero frame's own fixture, up
//    to the alm and back. *Malerwinkel Loop* is OpenStreetMap relation 2428487.
//  - **Two waymarked routes**, relations 193469 and 222506, with their own ids
//    and tags, which is what a row draws the blaze and the signposted ends
//    from. The other seeded routes have ids no relation has.
//

import CoreLocation
import Foundation
import OpenHikesData

#if DEBUG

nonisolated extension SeededCommunityTransport {
    static let showcaseKuehrointTitle = "Kührointalm and Back"
    static let showcaseMalerwinkelTitle = "Malerwinkel Loop"

    /// How far up the hero fixture *Kührointalm and Back* turns round: the alm.
    private static let kuehrointTurnMeters = 5000.0

    /// The listings `scenario` answers with.
    static func listings(servedBy scenario: Scenario) -> [CommunityListing] {
        scenario == .showcase ? showcaseListings : seededListings
    }

    /// The line a showcase walk follows, or nothing for every other listing.
    static func showcaseRoute(of listing: CommunityListing) -> [RouteCoordinate] {
        showcaseRoutes[listing.id] ?? []
    }

    /// Anna's walk up to the alm, with photographs, and Bern's lakeside loop.
    static let showcaseListings: [CommunityListing] = [
        showcaseListing(
            id: "showcase-listing-kuehroint",
            title: showcaseKuehrointTitle,
            authorID: blockableAuthorID,
            authorName: blockableAuthorName,
            photoCount: photographedCount
        ),
        showcaseListing(
            id: "showcase-listing-malerwinkel",
            title: showcaseMalerwinkelTitle,
            authorID: otherAuthorID,
            authorName: "Bern",
            photoCount: 0
        ),
    ].compactMap(\.self)

    private static let showcaseRoutes: [String: [RouteCoordinate]] = [
        "showcase-listing-kuehroint": outAndBack(
            bundledRoute("KoenigsseeRinnkendlsteig"),
            turningAt: kuehrointTurnMeters
        ),
        "showcase-listing-malerwinkel": bundledRoute("KoenigsseeMalerwinkel"),
    ].filter { !$0.value.isEmpty }

    private static func showcaseListing(
        id: String,
        title: String,
        authorID: String,
        authorName: String,
        photoCount: Int
    ) -> CommunityListing? {
        guard let route = showcaseRoutes[id], let start = route.first else { return nil }
        return CommunityListing(
            id: id,
            submissionID: "\(id)-submission",
            title: title,
            authorName: authorName,
            authorID: authorID,
            hikeDate: hikeDate,
            distanceMeters: route.lengthMeters,
            photoCount: photoCount,
            latitude: start.latitude,
            longitude: start.longitude,
            publishedAt: publishedDate
        )
    }

    /// `route` as far as `meters`, then back the way it came, with the way up's
    /// heights and as long as it took.
    private static func outAndBack(_ route: [RouteCoordinate], turningAt meters: Double) -> [RouteCoordinate] {
        let outward = route.prefix(walking: meters)
        guard let turn = outward.last?.timestamp else { return outward }
        let back = outward.reversed().dropFirst().map { point in
            var returning = point
            returning.timestamp = point.timestamp.map { turn.addingTimeInterval(turn.timeIntervalSince($0)) }
            return returning
        }
        return outward + back
    }

    static func bundledRoute(_ name: String) -> [RouteCoordinate] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "gpx"),
              let track = try? GPXImport.loadAll(from: url).tracks.first else { return [] }
        return track.route
    }
}

nonisolated extension SeededCuratedTrailSource {
    /// AV Weg 493, Königssee – Gotzenalm – Landtal, and AV Weg 444, Hammerstiel
    /// – Stubenalm – Watzmannhaus.
    static let gotzenalmRelationID: Int64 = 193_469
    static let watzmannhausRelationID: Int64 = 222_506

    /// Two of the waymarked routes OpenStreetMap has around the Königssee.
    static let showcaseTrails: [CuratedTrail] = [
        showcaseTrail(
            relationID: gotzenalmRelationID,
            fixture: "KoenigsseeGotzenalm",
            tags: [
                "name": "AV Weg 493 (Königssee - Gotzenalm - Landtal)",
                "route": "hiking",
                "network": "lwn",
                "ref": "493",
                "osmc:symbol": "red:red:white_bar:493:black",
                "operator": "Deutscher Alpenverein",
                "description": "Königssee - Gotzenalm - Landtal",
            ]
        ),
        showcaseTrail(
            relationID: watzmannhausRelationID,
            fixture: "HammerstielWatzmannhaus",
            tags: [
                "name": "AV Weg 444",
                "route": "hiking",
                "network": "lwn",
                "ref": "444",
                "osmc:symbol": "red:red:white_bar:444:black",
                "operator": "DAV Sektion Berchtesgaden",
                "description": "Hammerstiel - Stubenalm - Watzmannhaus",
            ]
        ),
    ].compactMap(\.self)

    private static func showcaseTrail(
        relationID: Int64,
        fixture: String,
        tags: [String: String]
    ) -> CuratedTrail? {
        let route = SeededCommunityTransport.bundledRoute(fixture)
        guard let box = box(enclosing: route) else { return nil }
        return CuratedTrail(
            relationID: relationID,
            name: tags["name"] ?? "",
            tags: tags,
            box: box,
            route: route
        )
    }
}

#endif
