//
//  CommunityTitleRequest.swift
//  OpenHikes
//
//  A title search, as ``CommunityBrowser`` remembers having asked it.
//
//  Its own file only because the browser's is at its length limit; nothing
//  but the browser makes one.
//

import Foundation

/// A title search: the normalized words, and the area its routes from
/// OpenStreetMap were looked for in. Two are the same question only when both
/// agree — see ``CommunityBrowser/search(matching:)``.
nonisolated struct CommunityTitleRequest: Equatable, Sendable {
    var title: String
    var area: CommunitySearchArea?
}
