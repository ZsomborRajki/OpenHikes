//
//  MapCaptionNotice.swift
//  OpenHikes
//
//  One line under a pill on the map: what it says, the glyph beside it, and
//  whether that glyph is a warning. A search that found nothing is an answer,
//  and one that was refused is a wait, so the two must not look alike.
//
//  What ``CuratedTrailNotice`` and ``TrailPointNotice`` have in common, so that
//  ``MapAreaSearchView`` can draw either.
//

import Foundation

nonisolated struct MapCaptionNotice: Equatable, Sendable {
    let text: String
    /// An SF Symbol name, drawn at caption size beside the sentence.
    let symbolName: String
    /// Orange and a triangle, or neither.
    let isWarning: Bool
}
