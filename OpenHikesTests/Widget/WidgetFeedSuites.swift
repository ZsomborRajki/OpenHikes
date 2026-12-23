//
//  WidgetFeedSuites.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
import SwiftData
import Testing

/// Both child suites share one App Group file, so they must not run beside
/// each other even when they are selected together.
@Suite("Widget feeds", .serialized, .enabled(if: SharedStoreProbe.isAvailable))
struct WidgetFeedSuites {}
