//
//  RouteTint.swift
//  OpenHikes
//
//  The one palette every route colour comes out of.
//
//  A hike the library is about to own takes a colour by chance, once, and
//  stores it. A listing is fetched again on every search and owns nothing, so
//  it takes ``RouteTint/stable(for:)``: the same colour in the row, on the pin
//  and along the line, in this launch and the next.
//

import OpenHikesShared
import SwiftUI

/// `nonisolated`, because its callers include `Hike`'s SwiftData-generated
/// members and ``CommunityListing``.
nonisolated enum RouteTint {
    /// Fixed, so that every hue stays legible on the map and behind a white
    /// glyph: at full saturation a yellow route vanishes into a sunlit tile,
    /// and at full brightness a white glyph has nothing to stand against.
    private static let saturation: Double = 0.65
    private static let brightness: Double = 0.85

    /// How finely ``stable(for:)`` divides the wheel. A coarser one would make
    /// two unrelated trails collide more often.
    private static let hueSteps: UInt64 = 3600

    static func color(hue: Double) -> Color {
        Color(hue: hue, saturation: Self.saturation, brightness: Self.brightness)
    }

    /// A colour for something that is about to be stored. The generator is a
    /// parameter, so that a test can reproduce a failure on the hue that
    /// caused it.
    static func random<G: RandomNumberGenerator>(using generator: inout G) -> Color {
        color(hue: .random(in: 0..<1, using: &generator))
    }

    /// The same, from the system's randomness.
    ///
    /// Not `random(using:)` over a local `SystemRandomNumberGenerator`: that
    /// is an empty struct with no storage behind `&generator`, and the thread
    /// sanitizer, which instruments the access anyway, crashed on it.
    static func random() -> Color {
        color(hue: .random(in: 0..<1))
    }

    /// A colour for something that is not stored, addressed by whatever
    /// identifies it. Not `hashValue`, which Swift seeds per process.
    /// ``StableHasher`` keeps apart ids that differ in their last digit, as
    /// consecutive OSM relations' do.
    static func stable(for key: String) -> Color {
        color(hue: Double(StableHasher.hash(key) % Self.hueSteps) / Double(Self.hueSteps))
    }
}
