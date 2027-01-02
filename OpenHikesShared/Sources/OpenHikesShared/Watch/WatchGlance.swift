//
//  WatchGlance.swift
//  OpenHikesShared
//
//  What the watch's complication knows about the watch's own recording, and
//  every decision it makes about it.
//
//  The complication is a process of its own. The recorder writes this snapshot
//  into the watch's own App Group, and the extension reads that and nothing
//  else, and computes no figure. It never crosses to the phone: see
//  ``WatchRecordedWalk``.
//

import Foundation

public struct WatchGlance: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case idle = "idle"
        case paused = "paused"
        case recording = "recording"
    }

    public var state: State
    public var distanceMeters: Double
    /// The recording's clock with its pauses taken out, as of ``updatedAt``.
    public var activeSeconds: TimeInterval
    public var updatedAt: Date

    public init(state: State, distanceMeters: Double, activeSeconds: TimeInterval, updatedAt: Date) {
        self.state = state
        self.distanceMeters = distanceMeters
        self.activeSeconds = activeSeconds
        self.updatedAt = updatedAt
    }

    public static func idle(at date: Date) -> Self {
        Self(state: .idle, distanceMeters: 0, activeSeconds: 0, updatedAt: date)
    }
}

public enum WatchGlanceDisplay: Equatable, Sendable {
    /// Nothing is being recorded: the app's glyph, and a tap opens it.
    case idle
    /// A paused recording: the distance and the frozen clock.
    case paused(distance: Distance, elapsed: Elapsed)
    /// A running one: the distance, and a clock the system ticks from
    /// `timerStart` without a timeline entry per second.
    case recording(distance: Distance, timerStart: Date)

    /// How far the recording has come, as the face draws it and as VoiceOver is
    /// given it, with its unit in words.
    public struct Distance: Equatable, Sendable {
        public let text: String
        public let spoken: String

        init(meters: Double, locale: Locale) {
            text = WidgetFormat.length(meters: meters, locale: locale)
            spoken = WidgetFormat.length(meters: meters, locale: locale, width: .wide)
        }
    }

    /// A stopped clock, drawn and spoken as ``Distance`` is.
    public struct Elapsed: Equatable, Sendable {
        public let text: String
        public let spoken: String

        init(seconds: TimeInterval, locale: Locale) {
            text = WidgetFormat.duration(seconds: seconds)
            spoken = WidgetFormat.spokenDuration(seconds: seconds, locale: locale)
        }
    }

    /// How long a recording's glance is believed without a fresh write. Long,
    /// because a hiker standing still with a recording running writes nothing.
    /// It is for an app that died mid-walk, whose clock would tick on.
    public static let staleAfter: TimeInterval = 6 * 3600

    public init(_ glance: WatchGlance?, now: Date, locale: Locale = .current) {
        guard let glance, glance.state != .idle,
              now.timeIntervalSince(glance.updatedAt) < Self.staleAfter else {
            self = .idle
            return
        }
        let distance = Distance(meters: glance.distanceMeters, locale: locale)
        switch glance.state {
        case .recording:
            let timerStart = glance.updatedAt.addingTimeInterval(-glance.activeSeconds)
            self = .recording(distance: distance, timerStart: timerStart)
        case .paused:
            self = .paused(distance: distance, elapsed: Elapsed(seconds: glance.activeSeconds, locale: locale))
        case .idle:
            self = .idle
        }
    }
}

/// The complication's timeline for one read of the glance.
///
/// A recording gives way to the idle face when its glance goes stale, counted
/// from when it was written: WidgetKit reloads a timeline for reasons of its
/// own, and counted from the read the moment would move back with each. An
/// entry and not a reload request, which the system treats as a hint.
public enum WatchGlanceTimeline {
    public struct Entry: Equatable, Sendable {
        public let date: Date
        public let display: WatchGlanceDisplay
    }

    public static func entries(for glance: WatchGlance?, now: Date, locale: Locale = .current) -> [Entry] {
        let current = Entry(date: now, display: WatchGlanceDisplay(glance, now: now, locale: locale))
        guard let glance, current.display != .idle else { return [current] }
        let staleAt = glance.updatedAt.addingTimeInterval(WatchGlanceDisplay.staleAfter)
        return [current, Entry(date: staleAt, display: .idle)]
    }
}

/// Whether a new glance is worth writing and a complication reload, which
/// WidgetKit budgets. A change of state always is, because it is what the hiker
/// looks at the wrist to confirm; a distance only once it has moved far enough,
/// long enough after the last.
public enum WatchGlanceReloadPolicy {
    public static let minimumDistanceMeters = 250.0
    public static let minimumInterval: TimeInterval = 5 * 60

    public static func shouldReload(from previous: WatchGlance?, to next: WatchGlance) -> Bool {
        guard let previous else { return true }
        if previous.state != next.state { return true }
        guard next.state == .recording else { return false }
        return abs(next.distanceMeters - previous.distanceMeters) >= minimumDistanceMeters
            && next.updatedAt.timeIntervalSince(previous.updatedAt) >= minimumInterval
    }
}

public enum WatchGlanceStore {
    /// The watch's own App Group, never the phone's, registered for both bundle
    /// identifiers in the developer portal.
    public static let appGroupID = "group.tappium.com.OpenHikes.watch"
    public static let widgetKind = "WatchRecordingGlance"
    private static let fileName = "watch-glance.json"

    static func url(in container: URL) -> URL {
        container.appending(path: fileName)
    }

    private static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    public static func load(from container: URL? = nil) -> WatchGlance? {
        guard let directory = container ?? containerURL,
              let data = try? Data(contentsOf: url(in: directory)) else { return nil }
        return try? JSONDecoder().decode(WatchGlance.self, from: data)
    }

    /// Atomically, so that the extension never reads half of one.
    @discardableResult public static func save(_ glance: WatchGlance, to container: URL? = nil) -> Bool {
        guard let directory = container ?? containerURL,
              let data = try? JSONEncoder().encode(glance) else { return false }
        return (try? data.write(to: url(in: directory), options: .atomic)) != nil
    }
}
