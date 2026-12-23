//
//  WatchLaunchEnvironment.swift
//  OpenHikesWatch
//
//  How this process was launched, for the watch, as `AppLaunchEnvironment` is
//  for the phone. The arguments are parsed only in a `DEBUG` build.
//
//  No suite launches this app. `Scripts/watch-screenshots.sh` does, once a
//  frame, and it opens on the screen it is to show because `simctl` cannot tap
//  a watch.
//

import Foundation
import OpenHikesShared

nonisolated enum WatchLaunchEnvironment {
    /// Which screen a launch asked to open on: those a store listing shows.
    enum Screen: String, CaseIterable, Sendable {
        /// One trail with its figures sheet up.
        case figures = "figures"
        /// One trail, open as a map.
        case map = "map"
        /// The Record tab.
        case record = "record"
        /// The hiker's trails, which is where the app opens anyway.
        case trails = "trails"
    }

    /// What a recording is doing, when a launch asked for one.
    enum RecordingState: String, CaseIterable, Sendable {
        case paused = "paused"
        case running = "running"
    }

    struct Configuration: Equatable, Sendable {
        let isUITesting: Bool
        let screen: Screen
        /// `0` leaves the library empty, which draws the
        /// waiting-for-your-iPhone state.
        let seededTrailCount: Int
        /// Whether the watch holds the trail's geometry, which arrives apart
        /// from the library. `--ui-test-withhold-trail` shows the screen that
        /// waits for it.
        let holdsTrail: Bool
        /// `0...1` along the trail, or `nil` before a first fix.
        let followFraction: Double?
        let watchRecording: RecordingState?
        let phoneRecording: RecordingState?
        let queuedWalkCount: Int

        static let production = Self()

        private init() {
            isUITesting = false
            screen = .trails
            seededTrailCount = 0
            holdsTrail = false
            followFraction = nil
            watchRecording = nil
            phoneRecording = nil
            queuedWalkCount = 0
        }

        #if DEBUG
        private static let uiTestingArgument = "--ui-testing"
        private static let screenPrefix = "--ui-test-screen="
        private static let seedTrailsPrefix = "--ui-test-seed-trails="
        private static let withholdTrailArgument = "--ui-test-withhold-trail"
        private static let followPrefix = "--ui-test-follow="
        private static let recordingPrefix = "--ui-test-recording="
        private static let phoneRecordingPrefix = "--ui-test-phone-recording="
        private static let queuedWalksPrefix = "--ui-test-queued-walks="

        /// Enough to fill a 49 mm list and leave it scrollable.
        private static let maximumSeededTrails = 12
        private static let maximumQueuedWalks = 9

        init(arguments: [String]) {
            // Every flag below is inert without `--ui-testing`.
            guard arguments.contains(Self.uiTestingArgument) else {
                self = .production
                return
            }
            isUITesting = true
            screen = Self.value(of: Self.screenPrefix, in: arguments)
                .flatMap(Screen.init(rawValue:)) ?? .trails
            // A launch that named another screen wants a trail to look at, so
            // the library is seeded unless it was asked for empty.
            let requestedTrails = Self.value(of: Self.seedTrailsPrefix, in: arguments)
                .flatMap(Int.init)
            seededTrailCount = (requestedTrails ?? 6).clamped(to: 0...Self.maximumSeededTrails)
            // An opt-out, because the two screens that show the waiting state
            // are the two that otherwise imply the trail is here.
            holdsTrail = (screen == .map || screen == .figures)
                && !arguments.contains(Self.withholdTrailArgument)
            followFraction = Self.value(of: Self.followPrefix, in: arguments)
                .flatMap(Double.init)
                .map { $0.clamped(to: 0...1) }
            watchRecording = Self.value(of: Self.recordingPrefix, in: arguments)
                .flatMap(RecordingState.init(rawValue:))
            phoneRecording = Self.value(of: Self.phoneRecordingPrefix, in: arguments)
                .flatMap(RecordingState.init(rawValue:))
            let requestedWalks = Self.value(of: Self.queuedWalksPrefix, in: arguments)
                .flatMap(Int.init)
            queuedWalkCount = (requestedWalks ?? 0).clamped(to: 0...Self.maximumQueuedWalks)
        }

        /// The text after a `--flag=` prefix. The last one wins, so that a
        /// script can append an override.
        private static func value(of prefix: String, in arguments: [String]) -> String? {
            arguments.last { $0.hasPrefix(prefix) }
                .map { String($0.dropFirst(prefix.count)) }
        }
        #endif
    }

    static let configuration: Configuration = {
        #if DEBUG
        Configuration(arguments: ProcessInfo.processInfo.arguments)
        #else
        .production
        #endif
    }()
}
