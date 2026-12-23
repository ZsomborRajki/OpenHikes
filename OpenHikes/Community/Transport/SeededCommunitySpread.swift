//
//  SeededCommunitySpread.swift
//  OpenHikes
//
//  Where each seeded hike stands on the map, so that their pins do not draw as
//  one.
//
//  A pin's coordinate is a stored field on the listing and its line's comes
//  from `route(of:)`, so both have to move by this.
//

import Foundation

#if DEBUG

nonisolated extension SeededCommunityTransport {
    /// How far apart two seeded hikes start: about 550 m of latitude and 220 m
    /// of longitude a step.
    ///
    /// Far enough that the markers do not declutter into one, and close enough
    /// that the set fits above a half-height sheet. Well inside
    /// ``CommunityQueryPolicy/minimumRadiusMeters``, and nearer than the
    /// curated routes, which keeps the merged answer's order.
    static let listingSpreadLatitude = 0.005
    static let listingSpreadLongitude = 0.003

    /// The seeded titles in the order their start points are spread. A list and
    /// not a hash of the id, because Swift seeds its hasher per process and the
    /// hikes would move on every launch.
    static let spreadOrder = [
        ridgeTitle, lakeTitle, scrambleTitle, queuedTitle, queuedPhotographedTitle,
    ]

    /// Where `title` sits in the spread, or past the end for anything not
    /// seeded here.
    static func spreadIndex(title: String) -> Int {
        spreadOrder.firstIndex(of: title) ?? spreadOrder.count
    }

    /// How far this listing's start stands from the trailhead, in degrees.
    static func spreadLatitude(of title: String) -> Double {
        Double(spreadIndex(title: title)) * listingSpreadLatitude
    }

    /// In two columns, so that the pins do not stand along one line.
    static func spreadLongitude(of title: String) -> Double {
        Double(spreadIndex(title: title) % 2) * listingSpreadLongitude
    }
}

#endif
