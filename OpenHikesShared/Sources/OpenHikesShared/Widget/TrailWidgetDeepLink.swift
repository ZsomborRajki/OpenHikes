//
//  TrailWidgetDeepLink.swift
//  OpenHikesShared
//
//  The URL a widget tap hands back to the app, and the parser that turns it
//  back into a destination, together so that no link is written that the app
//  does not know.
//
//  The Stop is the Live Activity's (`HikeActivityControlIntents.swift`). A build
//  from before it does not know the link, and only opens.
//
//  The scheme needs no registration, because the system routes a `widgetURL` to
//  the app that owns the widget. Only a link opened from outside the app would.
//

import Foundation

public enum TrailWidgetDeepLink {
    public enum Destination: Equatable, Sendable {
        case hike(UUID)
        case recording
        /// The live recording, with Stop's question asked.
        case stopRecording
    }

    public static let scheme = "openhikes"
    private static let hikeHost = "hike"
    private static let recordingHost = "recording"
    private static let stopPath = "/stop"

    /// Link to a specific hike's detail view.
    public static func url(hikeID: UUID) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = hikeHost
        components.path = "/\(hikeID.uuidString)"
        return components.url
    }

    public static func recordingURL() -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = recordingHost
        return components.url
    }

    /// Link to the live recording, asking Stop's question once it is open.
    public static func stopRecordingURL() -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = recordingHost
        components.path = stopPath
        return components.url
    }

    /// What a link points at, or `nil` for one this build does not know, a later
    /// version's included, which then only opens the app.
    public static func destination(from url: URL) -> Destination? {
        guard url.scheme == scheme else { return nil }
        switch url.host {
        case hikeHost:
            guard let id = UUID(uuidString: url.lastPathComponent) else { return nil }
            return .hike(id)

        case recordingHost:
            switch url.path {
            case "": return .recording
            case stopPath: return .stopRecording
            default: return nil
            }

        default: return nil
        }
    }
}
