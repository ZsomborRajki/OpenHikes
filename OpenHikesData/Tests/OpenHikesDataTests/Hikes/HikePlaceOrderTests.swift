//
//  HikePlaceOrderTests.swift
//  OpenHikesDataTests
//
//  The order a hike's places come out of the store in, where its line does not
//  decide it.
//

import Foundation
import OpenHikesData
import SwiftData
import Testing

@Suite("The order of a hike's places")
struct HikePlaceOrderTests {
    private static let start = Date(timeIntervalSince1970: 1_750_000_000)
    private static let count = 12
    /// Seven steps on each time, so that neither the order the rows went in nor
    /// its reverse is the order they were marked in.
    private static let insertion = (0..<count).map { $0 * 7 % count }

    /// Everything stands at one spot, where a line has nothing to tell the
    /// places apart by.
    private static func place(_ index: Int) -> TrailPlace {
        TrailPlace(
            latitude: Fixture.ridgeRoute[0].latitude,
            longitude: Fixture.ridgeRoute[0].longitude,
            name: "Place \(index)"
        )
    }

    /// A saved hike along `route` with ``count`` places, the one at each index
    /// marked at `moment` of it.
    private static func container(
        along route: [RouteCoordinate],
        markedAt moment: (Int) -> Date
    ) throws -> ModelContainer {
        let context = try Fixture.modelContext()
        let hike = Hike(title: "Ridge Loop", distanceMeters: 0, route: route)
        context.insert(hike)
        for index in insertion {
            hike.addPlace(place(index), in: context, now: moment(index))
        }
        try context.save()
        return context.container
    }

    /// The names and ids as a later launch lists them.
    private static func listed(in container: ModelContainer) throws -> [TrailPlace] {
        let context = ModelContext(container)
        let hike = try #require(try context.fetch(FetchDescriptor<Hike>()).first)
        return hike.orderedPlaces.map(\.place)
    }

    @Test("places the line does not order are listed as they were marked", arguments: [[], Fixture.ridgeRoute])
    func listedAsMarked(route: [RouteCoordinate]) throws {
        let container = try Self.container(along: route) { index in
            Self.start.addingTimeInterval(Double(index) * 60)
        }

        #expect(try Self.listed(in: container).map(\.name) == (0..<Self.count).map { "Place \($0)" })
    }

    @Test("places marked at one moment are listed by id")
    func oneMomentGoesByID() throws {
        let container = try Self.container(along: []) { _ in Self.start }

        let ids = try Self.listed(in: container).map(\.id)
        #expect(ids.count == Self.count)
        #expect(ids == ids.sorted())
    }
}
