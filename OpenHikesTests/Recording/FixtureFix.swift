//
//  FixtureFix.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes

/// Makes a suite's fixes, each at a latitude and longitude, seconds after one
/// fixed start. A suite keeps one, with the accuracy and the height its fixes
/// have, and calls it: `point(47.63, 12.86, at: 60)`.
nonisolated struct FixtureFix {
    static let start = Date(timeIntervalSince1970: 1_750_000_000) // swiftlint:disable:this no_magic_numbers

    var accuracy = 8.0
    var elevation: Double?
    /// Whether each fix is a meter higher for every minute since the start.
    var climbs = false

    func callAsFunction(
        _ latitude: Double,
        _ longitude: Double,
        at offset: TimeInterval,
        accuracy: Double? = nil,
        flags: RecordingPointFlags = []
    ) -> RecordingPoint {
        RecordingPoint(
            latitude: latitude,
            longitude: longitude,
            timestamp: Self.start.addingTimeInterval(offset),
            horizontalAccuracy: accuracy ?? self.accuracy,
            elevation: elevation.map { climbs ? $0 + offset / 60 : $0 },
            flags: flags
        )
    }
}
