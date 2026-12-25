//
//  TrailWalkSession+RouteEdits.swift
//  OpenHikes
//
//  A walk is bound to its line, so a line edited under it ends it.
//
//  Answered without reading the line on the main actor. Decoding `route`
//  there after any save, and hashing every point, is about 35 ms of 20,000
//  points, on every fix of a walk in a pocket. A caller that has read the
//  line off the main actor hands over its revision, and a moment with none in
//  hand makes a read of its own.
//

import Foundation
import OpenHikesData
import SwiftData

extension TrailWalkSession {
    /// How long a look at the walked line stands for the fixes matched on
    /// another hike's screen, which can come every second.
    static let walkedLineLookInterval: TimeInterval = 60

    /// Ends a walk whose hike's route is no longer the line it was started
    /// along: see ``TrailWalkEndReason/routeChanged``. The row it leaves has
    /// the old line's length.
    ///
    /// - Parameter known: a hike and the line it has now, read off the main
    ///   actor. A walk along another hike is left to
    ///   ``lookAtWalkedLineIfDue(at:)``.
    func endIfRouteChanged(knowing known: (hikeID: UUID, revision: String), at now: Date? = nil) {
        guard let record, let walkedHike, walkedHike.isAttached else { return }
        guard known.hikeID == walkedHike.id else {
            lookAtWalkedLineIfDue(at: now)
            return
        }
        guard !record.isAlong(revision: known.revision) else { return }
        finish(reason: .routeChanged, at: now ?? clock())
    }

    /// ``endIfRouteChanged(knowing:at:)`` for a moment that has no line in
    /// hand.
    ///
    /// One read at a time, made again if a write overtook it. An answer about a
    /// walk that has since ended says nothing about the next one, and one with
    /// no line asks whether the hike is still there.
    func checkWalkedLine(at now: Date? = nil) {
        guard lineLooks.inFlight == nil, let started = record?.startedAt, let walkedHike, walkedHike.isAttached
        else { return }
        let current = adoption
        let read = SelectedLine(fetch: lineLooks.fetch).read(of: walkedHike)
        let lookedAt = now ?? clock()
        lineLooks.inFlight = Task { [weak self] in
            let revision = await Self.revision(of: read)
            guard let self, current == adoption else { return }
            lineLooks.inFlight = nil
            guard record?.startedAt == started, let walkedHikeID else { return }
            if read.isReplaced {
                checkWalkedLine(at: now)
                return
            }
            lineLooks.last = WalkedLineLooks.Look(read: read, walkStartedAt: started, at: lookedAt)
            if let revision {
                endIfRouteChanged(knowing: (walkedHikeID, revision), at: now)
            } else {
                await discardWalkIfHikeGone()
            }
        }
    }

    /// The look out now, if any, for a suite to wait on.
    var lineCheck: Task<Void, Never>? { lineLooks.inFlight }

    /// ``checkWalkedLine(at:)`` at most once in ``walkedLineLookInterval``,
    /// unless a write through the hike's context has replaced the line. An edit
    /// mirrored from another device raises nothing here, and is heard within
    /// the interval.
    func lookAtWalkedLineIfDue(at now: Date?) {
        if let last = lineLooks.last, last.walkStartedAt == record?.startedAt, !last.read.isReplaced,
           (now ?? clock()).timeIntervalSince(last.at) < Self.walkedLineLookInterval {
            return
        }
        checkWalkedLine(at: now)
    }

    /// The line `read` holds, as a walk names it, or `nil` for a row the store
    /// no longer holds.
    @concurrent
    nonisolated private static func revision(of read: SelectedLine.Read) async -> String? {
        let route = await read.route
        return route.isEmpty ? nil : TrailWalkRecord.routeRevision(of: route)
    }
}

struct WalkedLineLooks {
    struct Look {
        /// Kept for ``SelectedLine/Read/isReplaced``. It holds the line it read
        /// until the next look replaces it.
        let read: SelectedLine.Read
        let walkStartedAt: Date
        let at: Date
    }

    var inFlight: Task<Void, Never>?
    var last: Look?
    /// How a look fetches the row, for a suite to count the reads.
    var fetch: @Sendable (ModelContext, PersistentIdentifier) throws -> Hike? = SelectedLine.fetchHike
}
