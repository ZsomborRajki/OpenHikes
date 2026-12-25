//
//  OpenWidgetBundle.swift
//  OpenWidget
//

import SwiftUI
import WidgetKit

@main
struct OpenWidgetBundle: WidgetBundle {
    /// The order is the order the widget gallery lists them in: Trail Stats
    /// first, by the owner's decision.
    var body: some Widget {
        TrailStatsWidget()
        TrailWidget()
        HikeRecordingControl()
        HikeLiveActivity()
    }
}
