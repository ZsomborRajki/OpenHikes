//
//  WatchTrailFixture.swift
//  OpenHikesSharedTests
//
//  The trails the watch link, storage and sent-trail suites hand about, built
//  in one place so that a change to `WatchTrailPackage` is one edit rather than
//  one a suite. A suite that needs a line of a particular shape builds its own.
//

import Foundation
@testable import OpenHikesShared

// swiftlint:disable no_magic_numbers

enum WatchTrailFixture {
    static let trailA = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA") ?? UUID()
    static let trailB = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB") ?? UUID()
    static let trailC = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC") ?? UUID()
    static let epoch = Date(timeIntervalSince1970: 1_700_000_000)

    static let rinnkendlsteigID = UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID()

    /// The Rinnkendlsteig as the library lists it.
    static let rinnkendlsteigRow = SharedHikeSummary(
        id: rinnkendlsteigID,
        name: "Rinnkendlsteig",
        date: epoch,
        distanceMeters: 12_400,
        durationSeconds: 18_000
    )

    static let rinnkendlsteig = WatchTrailPackage(
        hikeID: rinnkendlsteigID,
        title: "Rinnkendlsteig",
        tintHex: "#1B7F3B",
        totalDistanceMeters: 12_400,
        points: [
            WatchTrailPoint(latitude: 47.55, longitude: 12.98, elevationMeters: 610),
            WatchTrailPoint(latitude: 47.56, longitude: 12.99, elevationMeters: 980),
        ],
        elevationGainMeters: 470,
        sentAt: epoch
    )

    static func at(_ seconds: TimeInterval) -> Date {
        epoch.addingTimeInterval(seconds)
    }

    /// One trail whichever hike it is sent for, read `seconds` after the epoch.
    static func package(
        _ hikeID: UUID,
        at seconds: TimeInterval,
        title: String = "Thumsee Loop",
        requestID: UUID = UUID()
    ) -> WatchTrailPackage {
        WatchTrailPackage(
            hikeID: hikeID,
            title: title,
            tintHex: "#2E7D32",
            totalDistanceMeters: 8420.5,
            points: [
                WatchTrailPoint(latitude: 47.6961, longitude: 12.8543),
                WatchTrailPoint(latitude: 47.6972, longitude: 12.8559),
            ],
            sentAt: at(seconds),
            requestID: requestID
        )
    }
}

// swiftlint:enable no_magic_numbers
