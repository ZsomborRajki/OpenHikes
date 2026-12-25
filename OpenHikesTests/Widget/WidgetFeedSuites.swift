//
//  WidgetFeedSuites.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
import SwiftData
import Testing

/// The child suites share one App Group file, so no two may run beside each
/// other, even when they are selected together.
@Suite("Widget feeds", .serialized, .enabled(if: SharedStoreProbe.isAvailable))
struct WidgetFeedSuites {}
