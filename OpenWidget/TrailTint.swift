//
//  TrailTint.swift
//  OpenWidget
//
//  The color a trail or a recording is drawn in, with the green that stands
//  in for one that cannot be read.
//

import OpenHikesShared
import SwiftUI

nonisolated extension SharedTrailSnapshot {
    var tint: Color { Color(hex: tintHex) ?? .green }
}

nonisolated extension HikeActivityAttributes {
    var tint: Color { Color(hex: tintHex) ?? .green }
}
