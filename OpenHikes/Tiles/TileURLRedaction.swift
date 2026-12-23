//
//  TileURLRedaction.swift
//  OpenHikes
//
//  The one representation of a tile URL that may be written to the unified log.
//

import Foundation

nonisolated extension URL {
    /// This URL with every query value replaced by `redacted`, safe to log:
    /// Stadia and Thunderforest bill against a key in the query string.
    ///
    /// *Every* value, because each provider spells its key's name differently,
    /// and a list of names would fall out of step with ``TileProvider/all``.
    /// Which tile and which host are in the path, so the log loses nothing.
    /// Names are kept, so a request missing its key can still be told apart.
    var redactedForLogging: String {
        // A query that cannot be found cannot be shown to be gone, so only the
        // host is logged.
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else {
            return "<unparseable \(host() ?? "URL")>"
        }
        guard let items = components.queryItems else { return absoluteString }
        components.queryItems = items.map { item in
            URLQueryItem(name: item.name, value: item.value.map { _ in "redacted" })
        }
        return components.string ?? "<unrenderable \(host() ?? "URL")>"
    }
}
