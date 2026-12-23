//
//  TrailTravelMode+Label.swift
//  OpenHikes
//
//  What a travel mode is called on screen. In the app and not beside the
//  mode, because only the app target's build extracts strings into
//  `Localizable.xcstrings`.
//

import Foundation
import OpenHikesData

nonisolated extension TrailTravelMode {
    var label: String {
        switch self {
        case .walking: String(localized: "Walking")
        // A key of its own for the "Hiking" that the easiest difficulty grade
        // also reads in English: Russian names that grade «Пеший поход» and
        // this mode, beside «Пешком», «По тропам».
        case .hiking: String(localized: "travelMode.hiking", defaultValue: "Hiking")
        case .cycling: String(localized: "Cycling")
        case .driving: String(localized: "Driving")
        }
    }
}
