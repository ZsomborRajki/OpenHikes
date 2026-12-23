// The words belong to the app target, which extracts its String Catalog.

import Foundation
import OpenHikesData

nonisolated extension RouteShape {
    /// In the same words as a curated trail's ``TrailShape``.
    var displayName: String {
        switch self {
        case .loop: String(localized: "Loop")
        case .outAndBack:
            String(
                localized: "Out and back",
                comment: "A kind of line a hike is, beside “Loop” and “Point to point”: it comes back the way it went"
            )
        case .pointToPoint: String(localized: "Point to point")
        }
    }
}
