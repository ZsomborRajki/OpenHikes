//
//  RouteEditSources.swift
//  OpenHikes
//
//  What *Edit Route* works from: the hike's line as it is drawn, the line as it
//  was saved, the recorded trace and what the hike remembers of its edits.
//
//  The editor opens on the whole line, the saved one under the choices that
//  stand (``RouteAssembly``), with the hike's trim as two cuts on it. So a
//  handle can be dragged back over ground an earlier save cut off.
//
//  A record whose line another writer has since replaced opens as a hike never
//  edited: see ``RouteEdit/describes(_:)``.
//
//  The saved line and the trace are external storage, read in a context of
//  their own off the main actor, as ``ShownLine`` reads the hike's.
//

import Foundation
import OpenHikesData
import os
import SwiftData

nonisolated struct RouteEditSources: Equatable, Sendable {
    let current: [RouteCoordinate]
    /// ``Hike/originalRoute`` once an edit has kept one, and `current` until
    /// then.
    let saved: [RouteCoordinate]
    /// Empty where the hike kept none.
    let raw: [RouteCoordinate]
    let edit: RouteEdit?
    /// ``Hike/routeEditData`` as ``edit`` was read from it, or `nil` where
    /// `edit` is not the record as stored. *Looks Good* compares the bytes,
    /// because a record that holds a NaN, which ``RouteEdit/encoder()`` keeps,
    /// is never equal to itself decoded.
    let recordData: Data?
    /// Whether iCloud has brought an edited hike and not yet its original.
    /// Nothing can be edited until it has: the trim and the stretches are
    /// measured on that line.
    var isMissingOriginal = false
    /// See ``Hike/hasUnreadableRouteEdit``. Opened as a hike never edited, a
    /// save would write over its original.
    var isUnreadable = false

    private static let logger = Logger(subsystem: "OpenHikes", category: "RouteEdit")

    init(current: [RouteCoordinate]) {
        self.init(current: current, saved: current, raw: [], edit: nil)
    }

    init(
        current: [RouteCoordinate],
        saved: [RouteCoordinate],
        raw: [RouteCoordinate],
        edit: RouteEdit?,
        recordData: Data? = nil
    ) {
        self.current = current
        self.saved = saved
        self.raw = raw
        self.edit = edit
        self.recordData = recordData
    }

    /// The whole line before any step, with where each stretch to check is in
    /// it.
    func whole(under assembly: RouteAssembly?) -> RouteAssembly.Line {
        assembly?.line(saved: saved, raw: raw) ?? RouteAssembly.Line(route: saved, checkRanges: [:])
    }

    /// Whether a stretch is answered with fixes of a trace iCloud has not
    /// brought yet: nothing can be edited until it has.
    var isMissingTrace: Bool {
        edit?.assembly.map { !$0.isDrawable(raw: raw) } ?? false
    }

    /// Leaves out an answer drawn from a trace that has not come yet.
    func choices(of check: RouteCheck) -> [RouteCheck.Choice] {
        check.availableChoices.filter { RouteAssembly.canDraw($0, of: check, raw: raw) }
    }

    /// `current` is the line the hike's screens hold.
    @MainActor
    static func reading(
        _ hike: Hike,
        drawn current: [RouteCoordinate],
        in container: ModelContainer
    ) async -> Self {
        // Before anything is awaited, so the bytes and the record are one
        // save's.
        let data = hike.routeEditData
        guard let record = hike.routeEdit else {
            var sources = Self(current: current)
            sources.isUnreadable = data != nil
            return sources
        }
        guard await describes(current, record) else {
            return Self(current: current, saved: current, raw: [], edit: record.rebased)
        }
        // Still a record: a drive off the end is a look the hike owes with no
        // edit and no stretch to check.
        guard record.original != nil || record.assembly != nil else {
            return Self(current: current, saved: current, raw: [], edit: record, recordData: data)
        }
        let stored = await storedLines(of: hike.persistentModelID, in: container)
        // A hike never edited has no original.
        let isEdited = record.original != nil
        let hasOriginal = stored.original.count > 1
        var sources = Self(
            current: current,
            saved: isEdited && hasOriginal ? stored.original : current,
            raw: stored.raw,
            edit: record,
            recordData: data
        )
        sources.isMissingOriginal = isEdited && !hasOriginal
        return sources
    }

    /// Off the main actor, because it hashes the whole line.
    @concurrent
    private static func describes(_ current: [RouteCoordinate], _ record: RouteEdit) async -> Bool {
        record.describes(current)
    }

    @concurrent
    private static func storedLines(
        of id: PersistentIdentifier,
        in container: ModelContainer
    ) async -> (original: [RouteCoordinate], raw: [RouteCoordinate]) {
        assertOffMainThread("A hike's stored lines are read off the main thread")
        do {
            guard let hike = try SelectedLine.fetchHike(ModelContext(container), id) else { return ([], []) }
            return (hike.originalRoute, hike.rawRoute)
        } catch {
            logger.error("Could not read a hike's stored lines: \(error.localizedDescription, privacy: .public)")
            return ([], [])
        }
    }
}
