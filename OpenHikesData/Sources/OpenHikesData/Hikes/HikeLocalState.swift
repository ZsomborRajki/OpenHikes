//
//  HikeLocalState.swift
//  OpenHikes
//
//  The half of a hike that describes *this device's* disk, kept in its own
//  unmirrored store so CloudKit never sees it.
//
//  Everything here names files in this device's Application Support. Once the
//  app moved to SwiftData's own CloudKit mirroring, leaving these columns on
//  ``Hike`` stopped being a cosmetic problem and became a data-losing one:
//  mirroring syncs a whole row and resolves conflicts last-writer-wins, so a
//  second device's tile inventory would overwrite this one's. ``TileOwnership``
//  derives the tile claim set from exactly these two arrays, and
//  `TileCache.trimCache(claimedBy:)` deletes whatever no hike claims — so the
//  overwrite would strip this device of offline maps it really had downloaded,
//  at the next launch, with no way to notice.
//
//  A separate `@Model` in a second ``ModelConfiguration`` rather than a
//  relationship, because Core Data — and so SwiftData — forbids a relationship
//  that crosses two stores. The link is the hike's `id`, and ``Hike``'s
//  computed passthroughs are what keep that fact from leaking into the twenty
//  call sites that only ever wanted `hike.autoSavedTileKeys`.
//

import Foundation
import SwiftData

@Model
public final class HikeLocalState {
    /// The hike this belongs to, and the only way back to it: a cross-store
    /// relationship is not available, so the join is done by value.
    ///
    /// Indexed because every access goes through it — see
    /// ``Hike/localState`` — and a table scan per tile-ownership question
    /// would land on the main actor.
    #Index<HikeLocalState>([\.hikeID])

    public var hikeID: UUID

    /// Records of offline tile downloads for this hike, enough to recompute
    /// (and so measure and remove) exactly the tiles each one saved.
    public var offlineDownloads: [OfflineDownloadRecord] = []

    /// Cache keys of tiles auto-saved for this hike while browsing — recorded
    /// exactly, since (unlike ``OfflineDownloadRecord``) organic partial
    /// coverage can't be recomputed deterministically from a bounding box.
    ///
    /// Whether browsing saves any is one switch for the device, kept in its
    /// defaults rather than here: a hike holds what was saved for it, not
    /// whether more should be.
    public var autoSavedTileKeys: [String] = []

    /// The walk under way along this hike, between the milestones that write
    /// it — see ``TrailWalkRecord``.
    ///
    /// Device-local on purpose, and the reason it is a column here rather
    /// than a row in the mirrored store: a walk in progress is this phone's
    /// walk, and last-writer-wins between two devices would be exactly the
    /// tile-inventory bug this store exists to prevent. `nil` is the ordinary
    /// state, so the row costs nothing for a hike nobody is walking.
    public var walkInProgress: TrailWalkRecord?

    /// Positive evidence that this device created or recovered the recording
    /// journal for this hike. Only the recorder sets it; browsing a synced
    /// draft's map or adding a photo must never confer ownership.
    ///
    /// False also means unknown: a draft has no ownership evidence until
    /// a matching local journal is recovered. Retained after saving, but only
    /// consulted for `isRecording` rows by the abandoned-draft sweep.
    public var ownsRecordingDraft: Bool = false

    /// Whether this hike was written to *this* device's Health store, or a
    /// write of it was begun there.
    ///
    /// Here rather than on ``Hike`` for exactly the reason every other column
    /// in this file is: it describes a store that does not leave this device.
    /// Mirroring it would have a second phone ask its own Health about a write
    /// it never made, and — unlike the tile arrays — there would be no sweep
    /// that could notice, because a Health store nobody can read cannot be
    /// reconciled against.
    ///
    /// Set *before* the write's first call to Health, and never cleared while
    /// the hike exists. A write can leave something in Health on every way
    /// out of it, including a workout a locked phone saved without handing it
    /// back, and a write the process never came back to finish. Everything
    /// it saves carries the hike's own identifier, so a deletion needs only
    /// this: whether to ask.
    ///
    /// Read by ``HikeDeletion``, which is what it was stored for. A hike
    /// without it asks Health for nothing, and Health is a second store that
    /// must never hold a walk this app does not — see
    /// `HikeRecorder.exportToHealth`. It is read while the sidecar is still
    /// here and spent after the deletion commits, for the reason the photo
    /// files are; that ordering is argued in `HikeDeletion.swift`.
    public var wroteToHealth: Bool = false

    /// The line of the workout this device's Health is owed, or empty when
    /// it is owed none: an edit's replacement, or a hike's first write that
    /// has not landed — see `RouteEditWorkout` and `HikeWorkoutExport`.
    ///
    /// An edit takes the hike's workout out before it writes the new one, so
    /// a write that fails, or that this process never comes back to finish,
    /// leaves Health with neither. The line the edit was writing is filed
    /// here in the edit's own save, and taken off once Health has the new
    /// workout, so the write can be made again. Kept rather than worked out
    /// again from the hike, because the workout's line is not always the
    /// hike's: an edit that took the line's clock away writes the workout
    /// from the line before it (`EditedLine.workoutRoute`). A first write is
    /// filed here before Health hears anything, for the same reason: one
    /// Health could not take is made again rather than lost.
    ///
    /// Device-local for the reason ``wroteToHealth`` is, and gone with this
    /// row when the hike is deleted, which is what keeps a retry from
    /// writing a deleted hike back.
    @Attribute(.externalStorage) public var owedWorkoutRoute: [RouteCoordinate] = []

    /// The distance that workout carries.
    public var owedWorkoutDistanceMeters: Double = 0

    /// Which filing's line is owed, and the mark that one is: `nil` when none
    /// is. A scalar to fetch by, so finding what is owed does not read a
    /// line, and new at every filing, so a write of one line never takes a
    /// newer one off.
    public var owedWorkoutFiling: UUID?

    /// The watch recording this hike was imported from, or `nil` for a hike
    /// that came from anywhere else.
    ///
    /// This is what makes the import idempotent, and it is why the column
    /// exists at all: `transferUserInfo` guarantees delivery and guarantees
    /// nothing about *how many times* — a receipt lost on the way back leaves
    /// the watch holding a walk it will offer again on the next connection.
    /// Recognising the second arrival is the difference between that being
    /// free and it being a duplicate hike a hiker has to find and delete.
    ///
    /// Here rather than on ``Hike`` for the reason ``wroteToHealth`` is: it
    /// names something outside the synced store — a session on a watch paired
    /// with *this* phone, which is the only device that will ever receive that
    /// transfer. A second phone mirroring the column would learn an identifier
    /// it can do nothing with, and, unlike the tile arrays, there is no sweep
    /// that could notice.
    ///
    /// See `WatchWalkImport`, which is the only writer and the only reader
    /// besides `HikeDeletion`: a deletion takes this row with it, so it copies
    /// the identifier into a ``DeletedWatchWalk`` first.
    public var watchSessionID: UUID?

    /// This hike's place in a hand-ordered list, or `nil` while the list is
    /// still in date order.
    ///
    /// Device-local because a hand-ordered library is a statement about *this*
    /// phone's list. The position is also the one thing here that a second
    /// device could disagree about harmlessly — two phones with different
    /// orders are two hikers' worth of preference, not a conflict — and
    /// mirroring it would buy an ordering fight on every sync for something
    /// neither device can be wrong about.
    ///
    /// Set for **every** hike at once, by the first drag, or for none of them:
    /// a list that is half hand-ordered has no answer for where the rest go.
    /// See ``HikeListOrder``, which owns both halves of that.
    public var listOrder: Int?

    /// This hike's total climb and descent in metres, worked out once and kept.
    ///
    /// `nil` until something has needed them. They are not on ``Hike`` because
    /// they are not facts a second device would disagree about — they are a
    /// *cache* of what the route already says, and a cache belongs on the
    /// device that paid for it. Recomputing them on another phone costs one
    /// pass over a route it already has.
    ///
    /// Cached at all because the alternative is worse than it looks:
    /// ``Hike/routeStatistics`` walks every point of every route, and sorting
    /// a library by climb would do that for every hike on every redraw. See
    /// ``HikeListMetrics``, which fills these off the main actor.
    public var climbMeters: Double?
    public var descentMeters: Double?

    /// The route those cached figures measure, including heights and pauses.
    /// A local cache is not invalidated by the editor on another device, so
    /// ``HikeListMetrics`` compares this with the received route before
    /// reusing its figures. The walk's geometry-only revision deliberately
    /// ignores height changes and cannot stand in for this identity.
    public var elevationRouteRevision: String?

    /// The community submission this device has uploaded and still owes a
    /// review-queue entry for, or `nil` when there is nothing to finish.
    ///
    /// Sharing a hike is two separate saves — the submission, then the notice
    /// that puts it in front of a reviewer — and the second can fail after the
    /// first has succeeded. The submission is on the server by then and
    /// nothing can amend it, so the only repair that does not leave an orphan
    /// is to send the missing notice for *the same submission*; this is the
    /// name of the one to send it for. Written the moment the upload lands,
    /// cleared the moment the notice does.
    ///
    /// It is a to-do and not a fact about the hike, and that is why it is here
    /// rather than beside ``Hike/communitySubmissionID``. The mirrored column
    /// says *sent*, which is true on every device the moment it syncs; this
    /// says *this device still has to finish sending*, which is true of
    /// exactly one. Mirroring it would show a second phone a prompt it can
    /// answer — the notice save is idempotent, so that would even work — but
    /// it would also have two devices racing to repair one record, and it
    /// would cost a new `CD_Hike` column in two CloudKit environments for a
    /// state that lasts as long as one retry. The cost of keeping it here is
    /// stated rather than hidden: another device shows *waiting for review*
    /// until the first one repairs, and a reinstall that loses this row loses
    /// the prompt, which leaves the hike where it was before this existed.
    ///
    /// Read through ``Hike/pendingCommunityQueueing``, which says when the
    /// marker still counts — see ``CommunityQueueingMarker`` for the stale
    /// cases. ``CommunityPublisher/finishQueueing(_:transport:save:)`` clears
    /// it when the notice lands, and a newer send or a takedown clears it
    /// because it no longer describes anything.
    public var unqueuedSubmissionID: String?

    /// The contribution twin of ``unqueuedSubmissionID``: the photo submission
    /// this device has uploaded and still owes a review-queue entry for.
    ///
    /// A separate column for the reason the mirrored columns are a second
    /// pair — a hike can be in both conversations at once, and one marker
    /// would let a repaired route hide an unqueued set of pictures.
    public var unqueuedPhotoSubmissionID: String?

    public init(hikeID: UUID) {
        self.hikeID = hikeID
    }
}

// MARK: - Lookup

public extension HikeLocalState {
    /// The row for `hikeID`, or `nil` when this device has no local state
    /// for it.
    ///
    /// Deliberately does not create one. A read is a read: materialising a row
    /// because something asked whether a hike had offline maps would turn the
    /// hikes list into a writer, and a library of three hundred hikes into
    /// three hundred inserts on the first delete.
    static func existing(for hikeID: UUID, in context: ModelContext) -> HikeLocalState? {
        // `try?` because every caller of *this* spelling is a property
        // accessor with a meaningful empty answer — no stored tiles — and the
        // alternative is making `hike.autoSavedTileKeys` throwing at twenty
        // call sites to report a failure none of them could act on.
        try? fetchExisting(for: hikeID, in: context)
    }

    /// The same row, with a fetch that *failed* reported rather than answered.
    ///
    /// The two answers above are not interchangeable everywhere. A screen
    /// asking what a hike has downloaded can read "no row" as "no tiles" and
    /// be no worse than out of date; anything building a tile *claim set*
    /// cannot, because a hike missing from that set is not a hike that claims
    /// nothing — it is a hike whose tiles are about to be deleted while it
    /// goes on listing them. ``Hike/tileClaim()`` is the caller that needs the
    /// distinction, and it needs it in the type.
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
    /// Inserts only after a fetch that *succeeded* empty. A failed fetch says
    /// nothing about whether the row exists, and inserting on it would leave
    /// two rows for one `hikeID`, of which ``fetchExisting(for:in:)``'s
    /// `fetchLimit = 1` answers with whichever comes first, so tile claims,
    /// downloads or the walk in progress could vanish. The failure is thrown
    /// instead, and the caller drops the write it was for.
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
    /// (*Deliberate test seams* in `AGENTS.md`). Unbound outside a test.
    ///
    /// Task-local, so a binding cannot outlive its test. It holds the error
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
