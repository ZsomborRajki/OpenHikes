// The menu’s words belong to the app target, which extracts its String Catalog.

import Foundation
import OpenHikesData

nonisolated extension HikeListSort {
    /// Phrased as the answer to "show me the long ones", not as a column's
    /// name.
    var title: String {
        switch self {
        case .newest: String(localized: "Newest First")
        case .alphabetical: String(localized: "Name")
        case .longest: String(localized: "Longest")
        case .mostWalked: String(localized: "Most Hiked")
        case .hilliest: String(localized: "Hilliest")
        }
    }
}
