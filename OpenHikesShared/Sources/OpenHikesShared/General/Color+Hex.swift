//
//  Color+Hex.swift
//  OpenHikesShared
//
//  A subset of the app's own `OpenHikes/General/Color+Hex.swift`, which reads
//  a hike's stored tint and never produces one.
//

import SwiftUI

public extension Color {
    /// Parses "#RRGGBB" or "#RRGGBBAA" (with or without the leading `#`).
    /// Mirrors the app target's own `Color.init?(hex:)` exactly.
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard let value = UInt32(s, radix: 16) else { return nil }
        switch s.count {
        case 6:
            self.init(
                .sRGB,
                red: Double((value >> 16) & 0xFF) / 255,
                green: Double((value >> 8) & 0xFF) / 255,
                blue: Double(value & 0xFF) / 255,
                opacity: 1
            )
        case 8:
            self.init(
                .sRGB,
                red: Double((value >> 24) & 0xFF) / 255,
                green: Double((value >> 16) & 0xFF) / 255,
                blue: Double((value >> 8) & 0xFF) / 255,
                opacity: Double(value & 0xFF) / 255
            )
        default: return nil
        }
    }
}
