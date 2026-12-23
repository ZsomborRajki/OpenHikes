//
//  RecordingTrailContext.swift
//  OpenHikes
//
//  What the matcher can say about the trail under the hiker right now.

import Foundation

/// The trail the live matcher has the hiker on: its name, and what
/// OpenStreetMap records about the way itself.
///
/// The name is that of the trail the last leg ran along. The tags come from
/// the single way underfoot, because averaged across a leg they would describe
/// a surface nobody is walking on. Either can be missing without the other.
nonisolated struct RecordingTrailContext: Equatable, Sendable {
    let name: String?
    let surface: TrailSurface
    let difficulty: TrailDifficulty

    init(name: String?, surface: TrailSurface, difficulty: TrailDifficulty) {
        self.name = name
        self.surface = surface
        self.difficulty = difficulty
    }

    init(name: String?, edge: TrailGraphEdge) {
        self.init(
            name: name,
            surface: TrailSurface(edge: edge),
            difficulty: TrailDifficulty(edge: edge)
        )
    }

    /// The tags worth putting beside the name. Only surveyed ones, because a
    /// chip reading "Unknown" beside a trail name reads, at a glance, like a
    /// grade.
    var descriptors: [String] {
        var surveyed: [String] = []
        if difficulty.isSurveyed { surveyed.append(difficulty.displayName) }
        if surface.isSurveyed { surveyed.append(surface.displayName) }
        return surveyed
    }

    /// Whether there is nothing here worth drawing.
    var isEmpty: Bool {
        name == nil && descriptors.isEmpty
    }
}
