//
//  AppVersion.swift
//  OpenHikes
//
//  Which build this is, read from the bundle rather than written down, for the
//  tile and Overpass User-Agent and for the hiker who reports a bug.
//

import Foundation

/// The running build's version, as the App Store and a `v…` tag spell it.
/// `InfoPlistContractTests` holds the app's bundle to both keys, so neither
/// fallback is reached.
nonisolated enum AppVersion {
    /// What the App Store calls the version, and the first half of the
    /// `v<marketing>-<build>` tag.
    static let marketing = Bundle.main
        .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    /// The build number, which tells two TestFlight builds of one version
    /// apart.
    static let build = Bundle.main
        .object(forInfoDictionaryKey: "CFBundleVersion") as? String

    /// `1.0 (26)`, or just the marketing version where there is no build
    /// number to add.
    static var display: String {
        guard let build else { return marketing }
        return "\(marketing) (\(build))"
    }
}
