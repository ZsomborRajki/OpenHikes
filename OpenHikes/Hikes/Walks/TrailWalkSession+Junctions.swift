//
//  TrailWalkSession+Junctions.swift
//  OpenHikes
//
//  The line junction warnings are found along. See ``JunctionGuide``.
//

import OpenHikesData

extension TrailWalkSession {
    /// The walked line, for the warnings to find its junctions on and match
    /// fixes against: the profile in hand, or one read for the purpose — the
    /// line a *Record Instead* carries, by the same read. `nil` when there is
    /// no walk, its row is gone or the read failed.
    func lineForJunctions() async -> RouteProfile? {
        guard case let .along(profile) = await carriedLine() else { return nil }
        return profile
    }
}
