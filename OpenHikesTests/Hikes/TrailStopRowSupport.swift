//
//  TrailStopRowSupport.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData

extension TrailDraft {
    /// The points' rows in another order, each named by the place it has now:
    /// what a drag hands ``arrangeRows(_:)``.
    func rows(_ places: Int...) -> [String] {
        places.map { waypoints[$0].id.uuidString }
    }
}
