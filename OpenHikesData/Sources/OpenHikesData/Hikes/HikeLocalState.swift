//
//  HikeLocalState.swift
//  OpenHikes
//
//  The half of a hike that describes *this device*, kept in its own unmirrored
//  store so CloudKit never sees it.
//
//  Mirroring syncs a whole row and the last writer wins, so on ``Hike`` a
//  second device's tile inventory would overwrite this one's. ``TileOwnership``
//  derives the tile claims from these arrays, and
//  `TileCache.trimCache(claimedBy:)` deletes whatever no hike claims: the
//  overwrite would strip this device of maps it had downloaded. Every other
//  column here names something as local: a walk under way on this phone, this
//  device's Health store, a watch paired with it, a cache, work it has yet to
//  finish.
//
//  A `@Model` of its own rather than a relationship, because SwiftData forbids
//  a relationship that crosses two stores. The two are joined by the hike's
//  `id`, and ``Hike``'s computed passthroughs read and write these columns for
//  it.
//

import Foundation
import SwiftData

@Model
public final class HikeLocalState {
    /// The hike this belongs to, and the only way back to it. Indexed because
    /// every access goes through it.
    #Index<HikeLocalState>([\.hikeID])

    public var hikeID: UUID

    /// Records of offline tile downloads for this hike, enough to recompute
    /// (and so measure and remove) exactly the tiles each one saved.
    public var offlineDownloads: [OfflineDownloadRecord] = []

    /// Cache keys of tiles auto-saved for this hike while browsing, recorded
    /// one by one because, unlike ``OfflineDownloadRecord``'s, coverage left by
    /// browsing cannot be recomputed from a bounding box.
    public var autoSavedTileKeys: [String] = []

    /// The walk under way along this hike, or `nil`. Written at milestones and
    /// never per fix: see ``TrailWalkRecord``.
    public var walkInProgress: TrailWalkRecord?

    /// Positive evidence that this device created or recovered the recording
    /// journal for this hike. Only the recorder sets it: browsing a synced
    /// draft's map or adding a photo must never confer ownership.
    ///
    /// False also means unknown. Kept after saving, but consulted only for
    /// `isRecording` rows by the abandoned-draft sweep.
    public var ownsRecordingDraft: Bool = false

    /// Whether this hike was written to *this* device's Health store, or a
    /// write of it was begun there.
    ///
    /// Set *before* the write's first call to Health, and never cleared while
    /// the hike exists: a write can leave something in Health on every way out
    /// of it, one a locked phone or a killed process never finished included.
    /// Everything it saves carries the hike's own identifier, so a deletion
    /// needs only this, whether to ask (``HikeDeletion``).
    public var wroteToHealth: Bool = false

    /// The line of the workout this device's Health is owed, or empty when it
    /// is owed none: an edit's replacement (`RouteEditWorkout`), or a hike's
    /// first write that has not landed (`HikeWorkoutExport`).
    ///
    /// Filed before Health hears anything, an edit's in the edit's own save,
    /// and taken off once Health has the workout, so a write that fails or is
    /// never finished can be made again. Kept rather than worked out from the
    /// hike, because an edit that took the line's clock away writes the workout
    /// from the line before it (`EditedLine.workoutRoute`). It goes with this
    /// row when the hike is deleted, so no retry writes a deleted hike back.
    @Attribute(.externalStorage) public var owedWorkoutRoute: [RouteCoordinate] = []

    /// The distance that workout carries.
    public var owedWorkoutDistanceMeters: Double = 0

    /// Which filing's line is owed, or `nil` when none is. A scalar to fetch
    /// by, so that finding what is owed reads no line, and new at every filing,
    /// so that a write of one line never takes a newer one off.
    public var owedWorkoutFiling: UUID?

    /// The watch recording this hike was imported from, or `nil` for a hike
    /// that came from anywhere else.
    ///
    /// What makes the import idempotent: `transferUserInfo` guarantees delivery
    /// and not how many times, and a watch whose receipt was lost offers the
    /// walk again. `WatchWalkImport` alone writes it. A deletion takes this row
    /// with it, so `HikeDeletion` copies the identifier into a
    /// ``DeletedWatchWalk`` first.
    public var watchSessionID: UUID?

    /// This hike's place in a hand-ordered list, or `nil` while the list is in
    /// one of its sorts. Device-local by choice: the order is a preference
    /// about this phone's list, and mirrored it would be fought over at every
    /// sync.
    ///
    /// Set for **every** hike at once, by the first drag, or for none of them:
    /// see ``HikeListOrder``.
    public var listOrder: Int?

    /// This hike's total climb and descent in metres, or `nil` until something
    /// has needed them: a cache of what the route says, because sorting a
    /// library by climb would otherwise walk every point of every route.
    /// ``HikeListMetrics`` fills it.
    public var climbMeters: Double?
    public var descentMeters: Double?

    /// The route those cached figures measure, heights and pauses included. An
    /// editor on another device cannot clear this cache, so ``HikeListMetrics``
    /// compares this with the route before reusing the figures. The walk's own
    /// revision ignores heights and cannot stand in for it.
    public var elevationRouteRevision: String?

    /// The community submission this device has uploaded and still owes a
    /// review-queue entry for, or `nil` when there is nothing to finish.
    ///
    /// Sharing is two saves, the submission and then the notice that puts it in
    /// front of a reviewer, and the second can fail after the first has landed.
    /// Nothing can amend the submission by then, so the repair is the missing
    /// notice for *the same submission*. Written the moment the upload lands,
    /// cleared when the notice does
    /// (``CommunityUploadQueueing/finish(_:hike:transport:save:)``), by a newer
    /// send and by a reset.
    ///
    /// A to-do of this one device and not a fact about the hike, so it does not
    /// sync: another device shows *waiting for review* until this one repairs
    /// it. Read through ``Hike/pendingCommunityQueueing``, which says when it
    /// still counts.
    public var unqueuedSubmissionID: String?

    /// The photo submission this device still owes a review-queue entry for. A
    /// column of its own, because a hike can owe both, and one marker would let
    /// a repaired route hide an unqueued set of pictures.
    public var unqueuedPhotoSubmissionID: String?

    public init(hikeID: UUID) {
        self.hikeID = hikeID
    }
}

// MARK: - Lookup

public extension HikeLocalState {
    /// The row for `hikeID`, or `nil` when this device has no local state for
    /// it. Never creates one: asking whether a hike has offline maps would turn
    /// the hikes list into a writer.
    static func existing(for hikeID: UUID, in context: ModelContext) -> HikeLocalState? {
        // `try?` because every caller of this spelling is a property accessor
        // whose empty answer is meaningful and which could not act on a
        // failure.
        try? fetchExisting(for: hikeID, in: context)
    }

    /// The same row, with a fetch that *failed* thrown rather than answered as
    /// `nil`. Anything building a tile *claim set* needs the difference
    /// (``Hike/tileClaim()``): a hike missing from that set is one whose tiles
    /// are about to be deleted.
    static func fetchExisting(for hikeID: UUID, in context: ModelContext) throws -> HikeLocalState? {
        if let lookupFault { throw lookupFault.error }
        var descriptor = FetchDescriptor<HikeLocalState>(
            predicate: #Predicate { $0.hikeID == hikeID }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// The row for `hikeID`, created and inserted by the first local write.
    ///
    /// Inserts only after a fetch that *succeeded* empty. Inserting on a failed
    /// one would leave two rows for one `hikeID`, of which
    /// ``fetchExisting(for:in:)`` answers with whichever comes first, so
    /// claims, downloads or the walk in progress could vanish. The failure is
    /// thrown, and the caller drops its write.
    static func forHike(_ hikeID: UUID, in context: ModelContext) throws -> HikeLocalState {
        if let existing = try fetchExisting(for: hikeID, in: context) { return existing }
        let created = HikeLocalState(hikeID: hikeID)
        context.insert(created)
        return created
    }
}

// MARK: - Test seam

public extension HikeLocalState {
    /// A failure every lookup of the row throws before it fetches, so a suite
    /// can show what a write does when the unmirrored store's fetch fails
    /// (*Deliberate test seams* in `AGENTS.md`).
    ///
    /// It holds the error rather than a closure that makes one, because a
    /// function-typed `@TaskLocal` value is miscompiled under optimisation (see
    /// `SharedStore.ContainerOverride`).
    struct LookupFault: Sendable {
        let error: any Error

        public init(_ error: any Error) {
            self.error = error
        }
    }

    @TaskLocal static var lookupFault: LookupFault?
}
