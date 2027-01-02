//
//  HikeLocalState.swift
//  OpenHikesData
//
//  The half of a hike that describes *this device*, kept in its own unmirrored
//  store so CloudKit never sees it.
//
//  Mirroring syncs a whole row and the last writer wins, so on ``Hike`` a
//  second device's tile inventory would overwrite this one's, and
//  `TileCache.trimCache(claimedBy:)`, which deletes whatever no hike claims,
//  would strip this device of maps it had saved. Every other column is as
//  local: a walk under way on this phone, this device's Health store, a watch
//  paired with it, a cache, work it has yet to finish.
//
//  Not a relationship, because SwiftData forbids one that crosses two stores.
//  The rows are joined by the hike's `id`, and ``Hike``'s computed passthroughs
//  read and write these columns for it.
//

import Foundation
import SwiftData

@Model
public final class HikeLocalState {
    /// Every access goes through it: it is the only way back to the hike.
    #Index<HikeLocalState>([\.hikeID])

    public var hikeID: UUID

    /// Cache keys of tiles auto-saved for this hike while browsing, one by one
    /// because that coverage cannot be recomputed from a bounding box.
    public var autoSavedTileKeys: [String] = []

    /// Written at milestones and never per fix: see ``TrailWalkRecord``.
    public var walkInProgress: TrailWalkRecord?

    /// Positive evidence that this device created or recovered the recording
    /// journal for this hike. Only the recorder sets it: browsing a synced
    /// draft's map or adding a photo must never confer ownership. False also
    /// means unknown, and it is kept after saving, so ask it of `isRecording`
    /// rows only.
    public var ownsRecordingDraft: Bool = false

    /// Whether this hike was written to *this* device's Health store, or a
    /// write of it was begun there. Set *before* the write's first call to
    /// Health, and never cleared: a write can leave something in Health on
    /// every way out of it, one a locked phone or a killed process never
    /// finished included. What it saves carries the hike's own identifier, so a
    /// deletion needs only this, whether to ask (``HikeDeletion``).
    public var wroteToHealth: Bool = false

    /// The line of the workout this device's Health is owed, or empty: an
    /// edit's replacement (`RouteEditWorkout`), or a hike's first write that
    /// has not landed (`HikeWorkoutExport`).
    ///
    /// Filed before Health hears anything, in the save that keeps the hike or
    /// its edit, and taken off once Health has the workout or refuses it, so a
    /// write that fails or is never finished can be made again. Kept rather
    /// than worked out from the hike, because an edit that took the line's
    /// clock away writes the workout from the line before it
    /// (`EditedLine.workoutRoute`). It goes with this row when the hike is
    /// deleted, so no retry writes a deleted hike back.
    @Attribute(.externalStorage) public var owedWorkoutRoute: [RouteCoordinate] = []

    public var owedWorkoutDistanceMeters: Double = 0

    /// Which filing's line is owed, or `nil`. A scalar to fetch by, so that
    /// finding what is owed reads no line, and new at every filing, so that a
    /// write of one line never takes a newer one off.
    public var owedWorkoutFiling: UUID?

    /// The watch recording this hike was imported from, or `nil`. It makes the
    /// import idempotent: `WCSession` guarantees delivery and not how many
    /// times, and a watch whose receipt was lost offers the walk again. A
    /// deletion takes this row with it, so `HikeDeletion` copies the identifier
    /// into a ``DeletedWatchWalk`` first.
    public var watchSessionID: UUID?

    /// This hike's place in a hand-ordered list. Set for **every** hike at
    /// once, by the first drag, or for none of them: see ``HikeListOrder``.
    /// Device-local by choice: the order is a preference about this phone's
    /// list, and mirrored it would be fought over at every sync.
    public var listOrder: Int?

    /// What the hike's line climbs and descends, or `nil` for one with no
    /// heights. Kept so that a list in that order opens in it, and replaced
    /// whenever the line is read (the app's `HikeListMetrics`).
    public var climbMeters: Double?
    public var descentMeters: Double?

    /// The community submission this device has uploaded and still owes a
    /// review-queue entry for, or `nil`. Read through
    /// ``Hike/pendingCommunityQueueing``, which says when it still counts.
    ///
    /// Sharing is two saves, the submission and then the notice that puts it in
    /// front of a reviewer, and the second can fail after the first has landed.
    /// Nothing can amend the submission by then, so the repair is the missing
    /// notice for *the same submission* (``CommunityUploadQueueing``).
    ///
    /// A to-do of this one device, so it does not sync: another shows *waiting
    /// for review* until this one repairs it.
    public var unqueuedSubmissionID: String?

    /// The same for contributed photographs. A column of its own, because a
    /// hike can owe both, and one marker would let a repaired route hide an
    /// unqueued set of pictures.
    public var unqueuedPhotoSubmissionID: String?

    /// The community upload this device began and has no answer to, or `nil`.
    ///
    /// Written before the upload begins, because one whose answer never came
    /// may well have arrived, and nothing lists submissions: without its name
    /// nobody could find that copy again.
    public var unansweredUpload: UnansweredCommunityUpload?

    /// The same for contributed photographs.
    public var unansweredPhotoUpload: UnansweredCommunityUpload?

    /// Which photographs each upload from this device holds, until the upload
    /// is found to be gone and they can be sent again. An upload the hike no
    /// longer names is kept too: a photograph in it stays sent, whatever
    /// becomes of a later one, and a removal request has to name every copy.
    public var sentCommunityPhotos: [SentCommunityPhotos] = []

    public init(hikeID: UUID) {
        self.hikeID = hikeID
    }
}

// MARK: - Lookup

public extension HikeLocalState {
    /// The row for `hikeID`, or `nil`, which a failed fetch reads as too. Never
    /// creates one: asking whether a hike has offline maps would turn the hikes
    /// list into a writer.
    static func existing(for hikeID: UUID, in context: ModelContext) -> HikeLocalState? {
        try? fetchExisting(for: hikeID, in: context)
    }

    /// The same row, with a fetch that *failed* thrown. Anything building a
    /// tile *claim set* needs the difference (``Hike/claimedTileKeys()``): a
    /// hike missing from that set is one whose tiles are about to be deleted.
    static func fetchExisting(for hikeID: UUID, in context: ModelContext) throws -> HikeLocalState? {
        if let lookupFault { throw lookupFault.error }
        var descriptor = FetchDescriptor<HikeLocalState>(
            predicate: #Predicate { $0.hikeID == hikeID }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// Earlier builds could create another row after a failed lookup. The
    /// newest open walk can be on either row.
    static func openWalkState(for hikeID: UUID, in context: ModelContext) throws -> HikeLocalState? {
        if let lookupFault { throw lookupFault.error }
        let rows = try context.fetch(FetchDescriptor<HikeLocalState>(predicate: #Predicate { $0.hikeID == hikeID }))
        return rows.filter { $0.walkInProgress != nil }.max { lhs, rhs in
            (lhs.walkInProgress?.startedAt ?? .distantPast) < (rhs.walkInProgress?.startedAt ?? .distantPast)
        }
    }

    /// The rows of `hikeIDs`, by hike, in one fetch. A hike left out has none.
    static func fetchExisting(
        among hikeIDs: Set<UUID>,
        in context: ModelContext
    ) throws -> [UUID: HikeLocalState] {
        if let lookupFault { throw lookupFault.error }
        let rows = try context.fetch(FetchDescriptor<HikeLocalState>(
            predicate: #Predicate { hikeIDs.contains($0.hikeID) }
        ))
        return Dictionary(rows.map { ($0.hikeID, $0) }) { first, _ in first }
    }

    /// The row for `hikeID`, created and inserted by the first local write.
    ///
    /// Only after a fetch that *succeeded* empty. Inserting on a failed one
    /// would leave two rows for one `hikeID`, of which
    /// ``fetchExisting(for:in:)`` answers with whichever comes first, so claims
    /// or the walk in progress could vanish. The failure is thrown, and the
    /// caller drops its write.
    static func forHike(_ hikeID: UUID, in context: ModelContext) throws -> HikeLocalState {
        if let existing = try fetchExisting(for: hikeID, in: context) { return existing }
        let created = HikeLocalState(hikeID: hikeID)
        context.insert(created)
        return created
    }
}

// MARK: - Test seam

public extension HikeLocalState {
    /// A failure every lookup of the row throws before it fetches, for the
    /// suites (*Deliberate test seams* in `AGENTS.md`). It holds the error
    /// rather than a closure that makes one, because a function-typed
    /// `@TaskLocal` value is miscompiled under optimisation (see
    /// `SharedStore.ContainerOverride`).
    struct LookupFault: Sendable {
        let error: any Error

        public init(_ error: any Error) {
            self.error = error
        }
    }

    @TaskLocal static var lookupFault: LookupFault?
}
