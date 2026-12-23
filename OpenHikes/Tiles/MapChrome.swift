//
//  MapChrome.swift
//  OpenHikes
//
//  The appearance the controls over the map take, which follows the *map* and
//  not the phone. `MapView.applyTileSource(to:_:)` has the measurement behind
//  it.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The appearance of the controls drawn over one map.
nonisolated enum MapChrome: Equatable, Sendable {
    /// Dark at every hour, over a map drawn dark at every hour.
    case dark
    /// Light at every hour, over tiles that draw a light page at every hour.
    case light
    /// The phone's, over Apple's maps, as in Apple Maps.
    case system

    /// The one appearance the controls keep, or `nil` where they follow the
    /// phone. For SwiftUI drawn over the map rather than inside it.
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }

    /// Whether the map is drawn dark, with the phone in `phone`, for a screen
    /// that shows how a line is drawn on it.
    func isDark(onPhone phone: ColorScheme) -> Bool {
        (colorScheme ?? phone) == .dark
    }

    #if canImport(UIKit)
    /// What the map view overrides its own appearance with, for the UIKit
    /// controls inside it.
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: .unspecified
        }
    }
    #endif
}

extension MapBase {
    /// The appearance of the controls over this base.
    var chrome: MapChrome {
        guard let tileSource else { return .system }
        return TileProvider.vectorPalette(forProviderID: tileSource.providerID).isDark ? .dark : .light
    }
}

extension OpenHikesModel {
    /// The appearance of the map on screen, for a screen that is not handed the
    /// map.
    var mapChrome: MapChrome {
        TileProvider.renderable(id: storedSettings.tileProviderID, entitlement: entitlement.state)
            .renderedBase.chrome
    }
}
