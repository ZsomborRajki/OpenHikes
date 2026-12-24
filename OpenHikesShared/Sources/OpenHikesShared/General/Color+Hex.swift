//
//  Color+Hex.swift
//  OpenHikesShared
//
//  Reads the tint a hike stores, for every target that draws one. Only the app
//  writes it (`OpenHikes/General/Color+Hex.swift`).
//

import SwiftUI

public extension Color {
    /// Parses "#RRGGBB" or "#RRGGBBAA" (with or without the leading `#`).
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
