//
//  Hike+Presentation.swift
//  OpenHikes
//
//  The colors a hike is drawn in. What it is called and how long it is are in
//  `OpenHikesData` (`Hike+Naming.swift`).
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

extension Hike {
    /// With the alpha the hiker chose, for the map's line.
    var tint: Color { Color(hex: tintHex) ?? .green }

    /// `nil` when the hiker never picked one: the map then decides
    /// (``RouteStyle/defaultBorder(onDarkMap:)``).
    var pickedRouteBorder: Color? { Color(hex: routeBorderHex) }

    /// The hiker's own outline, or else the map's.
    func routeBorder(onDarkMap isDark: Bool) -> Color {
        pickedRouteBorder ?? RouteStyle.defaultBorder(onDarkMap: isDark)
    }

    /// A random, visually distinct tint for a new hike, from ``RouteTint``.
    nonisolated static func randomTintHex() -> String {
        #if DEBUG
        // A launch that asked for one color gets it every time.
        if let hue = AppLaunchEnvironment.launch.routeHue {
            return RouteTint.color(hue: hue).hexRGBA
        }
        #endif
        return RouteTint.random().hexRGBA
    }

    /// For everything but the map's line, so transparency reads only on the
    /// route.
    var tintOpaque: Color { tint.opaque }
}
