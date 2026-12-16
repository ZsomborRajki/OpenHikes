//
//  Hike+Presentation.swift
//  OpenHikes
//
//  The colours a hike is drawn in — the SwiftUI half of its presentation.
//  What it is called and how long it is are in `OpenHikesData`
//  (`Hike+Naming.swift`), beside the model.
//

import OpenHikesData
import SwiftUI

extension Hike {
    /// Full tint including the user's chosen alpha — used for the map polyline.
    var tint: Color { Color(hex: tintHex) ?? .green }

    /// The outline the hiker picked for the map polyline, with its alpha, or
    /// `nil` when they never picked one (or it is unreadable): the map decides
    /// that one — see ``RouteStyle/defaultBorder(onDarkMap:)``.
    var pickedRouteBorder: Color? { Color(hex: routeBorderHex) }

    /// The outline the polyline wears on a map drawn dark, or on one drawn
    /// light: the hiker's where they picked one, and the map's where not.
    func routeBorder(onDarkMap isDark: Bool) -> Color {
        pickedRouteBorder ?? RouteStyle.defaultBorder(onDarkMap: isDark)
    }

    /// A random, visually distinct route color, so each newly imported hike
    /// gets its own default tint instead of always green.
    ///
    /// The palette it comes out of is ``RouteTint``, which a community listing
    /// draws from too — by identity rather than by chance, since a listing has
    /// nowhere to keep the answer.
    nonisolated static func randomTintHex() -> String {
        #if DEBUG
        // A launch that asked for one colour gets it every time — see
        // ``AppLaunchEnvironment/routeHue``.
        if let hue = AppLaunchEnvironment.routeHue {
            return RouteTint.color(hue: hue).hexRGBA
        }
        #endif
        return RouteTint.random().hexRGBA
    }

    /// The same tint, from a caller-supplied source of randomness — so a test
    /// that sweeps generated tints can seed it and reproduce a failure on
    /// exactly the hue that caused it.
    nonisolated static func randomTintHex<G: RandomNumberGenerator>(using generator: inout G) -> String {
        RouteTint.random(using: &generator).hexRGBA
    }

    /// Tint forced fully opaque — used everywhere except the map line (graph,
    /// list-row tile, header dot, highlight dot), so transparency reads only
    /// on the route itself.
    var tintOpaque: Color { tint.opaque }
}
