//
//  HikeElevationFill.swift
//  OpenHikes
//
//  Heights for a hike in the library that has none, read once from the
//  elevation squares (``ElevationSquareLibrary``) and written onto it. Asked
//  when the hike is opened, not for the whole library, which would download the
//  squares of routes nobody may look at.
//
//  - The readings are interpolated onto every point
//    (``RouteHeightSamples/interpolating(_:)``), because ``RouteSteepness``
//    stops at a point with no height.
//  - Never across a pause: a cable car's rise stays off the level ground either
//    side. A stretch no reading lands on, in a file of very many segments, is
//    left without heights.
//  - Only a hike with no heights at all. A gap in a recording's is a gap in
//    what was measured, and filling it would splice two references that
//    disagree into one profile.
//  - Off the main actor up to the write, which the hike's own context makes.
//  - Asked again for each line that lands without heights (``Request``).
//

import Foundation
import OpenHikesData
import os
import SwiftData

enum HikeElevationFill {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Elevation")

    /// No usable height anywhere on it.
    nonisolated static func needsHeights(_ route: [RouteCoordinate]) -> Bool {
        route.count > 1 && !route.contains { $0.elevation?.isFinite == true }
    }

    /// `route` is the line its screen read. A walk still being recorded has
    /// none yet.
    static func canFill(_ hike: Hike, along route: [RouteCoordinate]) -> Bool {
        !hike.isRecording && needsHeights(route)
    }

    /// Reads heights for `route` from `source` and saves them onto `hike`.
    ///
    /// - Returns: whether the hike now has them. A refused save puts the line
    ///   back as it was.
    @discardableResult static func fill(
        _ hike: Hike,
        along route: [RouteCoordinate],
        from source: any CuratedElevationSourcing,
        in context: ModelContext,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) async -> Bool {
        guard canFill(hike, along: route) else { return false }
        guard let samples = await source.samples(of: route), !Task.isCancelled, hike.isAttached else { return false }
        // Read again: an edit or a sync may have replaced the line, or given
        // it heights, while the question was out.
        let read = SelectedLine().read(of: hike)
        guard let filled = await heights(on: read, from: samples), hike.isAttached, !hike.isRecording,
              !read.isReplaced else { return false }
        hike.replaceRoute(with: filled.route)
        do {
            try save(context)
        } catch {
            // Only our change, not a rollback: this is the shared UI context,
            // and other edits may be pending in it.
            hike.replaceRoute(with: filled.previous)
            logger.error("Heights for a hike could not be saved: \(error.localizedDescription, privacy: .public)")
            return false
        }
        return true
    }

    /// The line `read` holds, and that line with `samples`' heights on it.
    /// `nil` when it has heights by now, or the samples are of another line.
    ///
    /// `@concurrent`, because each of these walks the whole line and a plain
    /// `nonisolated async` function runs on its caller's executor.
    @concurrent
    nonisolated private static func heights(
        on read: SelectedLine.Read,
        from samples: RouteHeightSamples
    ) async -> (previous: [RouteCoordinate], route: [RouteCoordinate])? {
        let route = await read.route
        guard needsHeights(route), samples.describes(route) else { return nil }
        return (route, samples.interpolating(route))
    }
}

// MARK: - When the screen asks

extension HikeElevationFill {
    /// What ``HikeElevationPlaceholder`` keys its request on. By the line's
    /// ``ShownLine/revision`` too, or two lines without heights would be one
    /// request, and the second never asked about. Nothing else moves it,
    /// because each request reads squares.
    struct Request: Equatable {
        let lineRevision: Int
        /// False until the line has landed.
        let isFillable: Bool

        init(hike: Hike, line: ShownLine) {
            lineRevision = line.revision
            isFillable = line.current.map { canFill(hike, along: $0.route) } ?? false
        }

        @discardableResult func fill(
            _ hike: Hike,
            shown line: ShownLine,
            from source: any CuratedElevationSourcing,
            in context: ModelContext
        ) async -> Bool {
            guard isFillable, let route = line.current?.route else { return false }
            return await HikeElevationFill.fill(hike, along: route, from: source, in: context)
        }
    }
}
