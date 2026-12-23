//
//  SheetRouteIdentityTests.swift
//  OpenHikesTests
//
//  Which two routes are the same screen: every kind of route against every
//  other, and a route about a row that has been deleted, which
//  `NavigationStack` compares and hashes as it pops the row's screens.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Sheet route identity")
struct SheetRouteIdentityTests {
    /// One of every kind of route, about one hike and under one record name,
    /// so that only the kind and what it is keyed by tell them apart. `copy`
    /// changes what a listing, a queue entry or a photograph carries besides.
    private struct Screens {
        let hike: Hike
        let walk: HikeWalk
        let placeID = UUID()
        let spot = HikePlaceSpot(CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9))

        init(in context: ModelContext) {
            hike = Fixture.hike(in: context)
            walk = SheetRouteIdentityTests.walk(of: hike, in: context)
        }

        func routes(copy: String) -> [SheetRoute] {
            [
                .commonsPhoto(SheetRouteIdentityTests.photo(1, downloadedAs: copy)),
                .commonsPhotos([SheetRouteIdentityTests.photo(1, downloadedAs: copy)]),
                .communityHike(.stub(id: "record", title: copy)),
                .hike(hike),
                .newPlace(hike, spot),
                .offlineCountries,
                .pendingPhotos(.stub(id: "record", listingID: copy)),
                .pendingSubmission(.stub(id: "record", title: copy)),
                .place(hike, placeID),
                .placesAround(hike),
                .placesNearby(hike),
                .recording,
                .routeEdit(hike),
                .routeStyle(hike),
                .totals,
                .trailDraft,
                .walk(walk),
            ]
        }
    }

    private static func walk(of hike: Hike, in context: ModelContext) -> HikeWalk {
        let walk = HikeWalk(
            hikeID: hike.id,
            startedAt: .now,
            endedAt: .now,
            activeSeconds: 600,
            coveredIntervals: [0, 500],
            furthestDistanceMeters: 500,
            routeDistanceMeters: 1000,
            endReason: .ended
        )
        context.insert(walk)
        walk.hike = hike
        return walk
    }

    private static func photo(_ page: Int, downloadedAs file: String) -> CommonsPhoto {
        CommonsPhoto(
            pin: CommunityPhotoPin(capturedAt: .distantPast, coordinate: nil),
            fileURL: URL(filePath: "/tmp/\(file)/\(page).jpeg"),
            credit: CommonsPhotoCredit(
                author: nil,
                license: HikePhotoLicense(
                    name: "CC0",
                    url: nil,
                    sourceURL: URL(string: "https://commons.wikimedia.org/wiki/File:\(page).jpg")
                        ?? URL(filePath: "/")
                )
            )
        )
    }

    @Test("a route is the same screen as its own copy, and as no other kind of route")
    func everyKindEqualsItselfAlone() throws {
        let screens = Screens(in: try Fixture.modelContext())
        let routes = screens.routes(copy: "first")
        let copies = screens.routes(copy: "second")

        for index in routes.indices {
            let route = routes[index]
            for other in copies.indices {
                #expect((route == copies[other]) == (index == other), "\(route) against \(copies[other])")
            }
            #expect(route.hashValue == copies[index].hashValue, "\(route)")
        }
        #expect(Set(routes + copies).count == routes.count)
    }

    @Test("a route about another row, record, page or spot is another screen")
    func aRouteIsKeyedByWhatItIsAbout() throws {
        let context = try Fixture.modelContext()
        let screens = Screens(in: context)
        let hike = screens.hike
        let other = Fixture.hike(in: context)
        let first = Self.photo(1, downloadedAs: "a")
        let second = Self.photo(2, downloadedAs: "a")
        let elsewhere = HikePlaceSpot(screens.spot.coordinate)
        let pairs: [(SheetRoute, SheetRoute)] = [
            (.commonsPhoto(first), .commonsPhoto(second)),
            (.commonsPhotos([first, second]), .commonsPhotos([second, first])),
            (.communityHike(.stub(id: "a")), .communityHike(.stub(id: "b"))),
            (.hike(hike), .hike(other)),
            (.newPlace(hike, screens.spot), .newPlace(other, screens.spot)),
            (.newPlace(hike, screens.spot), .newPlace(hike, elsewhere)),
            (.pendingPhotos(.stub(id: "a")), .pendingPhotos(.stub(id: "b"))),
            (.pendingSubmission(.stub(id: "a")), .pendingSubmission(.stub(id: "b"))),
            (.place(hike, screens.placeID), .place(other, screens.placeID)),
            (.place(hike, screens.placeID), .place(hike, UUID())),
            (.placesAround(hike), .placesAround(other)),
            (.placesNearby(hike), .placesNearby(other)),
            (.routeEdit(hike), .routeEdit(other)),
            (.routeStyle(hike), .routeStyle(other)),
            (.walk(screens.walk), .walk(Self.walk(of: hike, in: context))),
        ]

        for (left, right) in pairs {
            #expect(left != right, "\(left) against \(right)")
        }
    }

    @Test("a walk is the same screen whichever context read its row")
    func aWalkIsItsRow() throws {
        let context = try Fixture.modelContext()
        let walk = Screens(in: context).walk
        try context.save()
        let again = try #require(try ModelContext(context.container).fetch(FetchDescriptor<HikeWalk>()).first)

        try #require(again !== walk)
        #expect(SheetRoute.walk(again) == .walk(walk))
        #expect(SheetRoute.walk(again).hashValue == SheetRoute.walk(walk).hashValue)
    }

    /// The save forgot the hike's line and photographs, which are decoded
    /// columns, so an identity that read either would trap here. Nothing asks
    /// a route anything before the deletion: a column read then would answer.
    @Test("a route about a deleted hike or walk still compares, hashes and names its hike")
    func aDeletedRowsRouteStillCompares() throws {
        let context = try Fixture.modelContext()
        let screens = Screens(in: context)
        let hikeID = screens.hike.id
        try context.save()

        context.delete(screens.walk)
        context.delete(screens.hike)
        try context.save()

        try #require(screens.hike.modelContext == nil && screens.walk.modelContext == nil, "the save detached them")
        let routes = screens.routes(copy: "first")
        let copies = screens.routes(copy: "second")
        #expect(routes == copies)
        #expect(routes.map(\.hashValue) == copies.map(\.hashValue))
        #expect(Set(routes).count == routes.count)
        #expect(routes.compactMap(\.hikeID) == Array(repeating: hikeID, count: 8))
    }
}
