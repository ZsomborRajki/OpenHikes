//
//  AppIconChoice.swift
//  OpenHikes
//
//  The icons the app can wear on the Home Screen: the standard one, which is
//  everybody's, and the ones OpenHikes Pro unlocks.
//
//  A raw value is the name of the icon's set in the asset catalog. The system
//  keeps that name for as long as the app is installed, so renaming a set
//  takes the icon off everybody who chose it. A new one needs a case here and
//  in `proIcons`, an `.appiconset` of that name, an image set for its preview,
//  and its name in the app target's
//  `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`. `AppIconChoiceTests` holds
//  the case to the built bundle.
//

import DeveloperToolsSupport
import Foundation

nonisolated enum AppIconChoice: String, CaseIterable, Identifiable {
    case alpenglow = "AppIconAlpenglow"
    case contours = "AppIconContours"
    case pixelHiker = "AppIconPixelHiker"
    case standard = "AppIcon"
    case starTrails = "AppIconStarTrails"
    case synthwave = "AppIconSynthwave"
    case trailMap = "AppIconTrailMap"

    /// What OpenHikes Pro unlocks, in the order it is shown.
    static let proIcons: [Self] = [.alpenglow, .starTrails, .synthwave, .contours, .trailMap, .pixelHiker]

    var id: Self { self }

    var needsPro: Bool { self != .standard }

    /// What UIKit calls it: the standard icon has no name.
    var alternateIconName: String? { needsPro ? rawValue : nil }

    /// What shows it inside the app: an icon set cannot be loaded as an image.
    @MainActor var preview: ImageResource {
        switch self {
        case .standard: .appIconMark
        case .alpenglow: .appIconAlpenglowPreview
        case .starTrails: .appIconStarTrailsPreview
        case .synthwave: .appIconSynthwavePreview
        case .contours: .appIconContoursPreview
        case .trailMap: .appIconTrailMapPreview
        case .pixelHiker: .appIconPixelHikerPreview
        }
    }

    var title: String {
        switch self {
        case .standard: String(localized: "Standard")
        case .alpenglow: String(localized: "Alpenglow")
        case .starTrails: String(localized: "Star Trails")
        case .synthwave: String(localized: "Synthwave")
        case .contours: String(localized: "Contours")
        case .trailMap: String(localized: "Trail Map")
        case .pixelHiker: String(localized: "Pixel Hiker")
        }
    }

    /// An icon this build does not know reads as the standard one, which is
    /// what the system draws once the set it was in is gone.
    init(alternateIconName: String?) {
        self = alternateIconName.flatMap(Self.init(rawValue:)) ?? .standard
    }
}
