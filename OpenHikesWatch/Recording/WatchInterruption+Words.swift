//
//  WatchInterruption+Words.swift
//  OpenHikesWatch
//
//  What the hiker is told of a recording that ended by itself, in the watch's
//  own catalog.
//

import Foundation
import OpenHikesShared

extension WatchInterruption {
    var words: String {
        switch self {
        case .anotherWorkout: String(localized: "Another workout ended this recording.")
        case .unexplained: String(localized: "This recording ended unexpectedly.")
        }
    }
}
