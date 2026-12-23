//
//  Hike.swift
//  OpenHikes
//
//  A recorded or imported hike, persisted with SwiftData and backing the Hikes list.
//

import Foundation
import SwiftData

@Model
public final class Hike {
    /// Each serves a query on that one column: `id` the lookup of a single
    /// hike, `date` the hikes list, `isRecording` the launch sweep for orphaned
    /// drafts. Not one compound index, which serves only a prefix of its
    /// columns.
    ///
    /// No `#Unique` on `id`: CloudKit mirroring forbids one, and it would turn
    /// a second hike with the same id into a silent upsert that loses the
    /// first.
    #Index<Hike>([\.id], [\.date], [\.isRecording])

    // Every non-optional column below needs an inline default: CloudKit
    // mirroring refuses to open a store whose mandatory attributes cannot be
    // backfilled, and the launch fails.

    /// Stable identity, also used to key the route drawn on the map.
    public var id = UUID()
    public var title: String = ""
    /// Total route length, in meters.
    public var distanceMeters: Double = 0
    /// Seconds from the route's first stamped point to its last, or `nil` for a
    /// route whose clock never ran: a drawn trail, a GPX without timestamps.
    /// The hike's *Duration*, by the rule ``HikeRouteStatistics/duration``
    /// follows.
    ///
    /// Stored so that Siri, Spotlight and the widget's catalogue need not
    /// decode every ``route`` for it. Written with the route and nowhere else,
    /// by the initializer and ``replaceRoute(with:)``. Mirrored. A row saved
    /// before the column existed reads as having no clock, and nothing converts
    /// it.
    public private(set) var durationSeconds: Double?
    /// Activity date — the GPX start time when available, otherwise the import date.
    public var date = Date.distantPast
    /// Route tint, stored as "#RRGGBB" or "#RRGGBBAA". The alpha is used only for
    /// the map polyline; other UI reads ``tintOpaque``.
    public var tintHex: String = "#1B7F3B"
    /// Map polyline width, in points.
    public var routeWidth: Double = 3
    /// How the map draws this route's line, as ``RouteLinePattern``'s stable
    /// string id rather than the enum, so an unknown value degrades to the
    /// default instead of failing to decode.
    public var routeLinePatternID: String = RouteLinePattern.default.rawValue
    /// The colour of the outline drawn around the map polyline
    /// (``RouteBorder``), stored like ``tintHex``. Empty until the hiker picks
    /// one, which the app draws in the border that stands off the map. "No
    /// border" is a colour faded to zero opacity.
    public var routeBorderHex: String = ""
    /// Ordered track points making up the route.
    ///
    /// Stored externally so mirroring carries it as a `CKAsset`: a day's
    /// recording is some twenty thousand points, a couple of megabytes encoded,
    /// and a `CKRecord`'s own fields have to stay under one, or the longest
    /// hikes silently fail to sync.
    ///
    /// Written through ``replaceRoute(with:)`` once the hike exists, and the
    /// setter is private so that the compiler holds every writer to it.
    @Attribute(.externalStorage) public private(set) var route: [RouteCoordinate] = []
    /// A user-chosen name that overrides the GPS/import-derived ``title``.
    /// `nil` means no override is set and the original title is displayed.
    public var customName: String?

    /// The unmatched GPS trace when trail matching moved a recorded route.
    /// Imported hikes and recordings that stayed raw leave this empty. External
    /// for the reason ``route`` is.
    @Attribute(.externalStorage) public var rawRoute: [RouteCoordinate] = []
    /// True while this row is the durable draft owned by an active recording.
    /// The route stays empty until Stop finalizes the draft in place: the fixes
    /// live in this device's `TrackJournal` until then.
    ///
    /// Mirrored, because SwiftData's sync cannot hold a row back, so a second
    /// device sees the draft as a hike with no line. The flag proves nothing
    /// about ownership, which is why cleanup asks ``ownsRecordingDraft``.
    public var isRecording: Bool = false

    /// Whether Follow This Trail shows the live position while browsing and
    /// allows a matched fix to start a new walk. An existing walk keeps its
    /// own phase when this changes. The persisted column name stays stable.
    public var autoFollowEnabled: Bool = true

    /// The public-database submission this hike was shared as, or `nil` if it
    /// was never shared from this account.
    ///
    /// Written only once CloudKit has accepted the upload
    /// (``CommunityPublisher``). It says *sent* and never *published*: only
    /// ``communityListingID`` can say that.
    ///
    /// Mirrored, because sharing is an act of the account: a second device must
    /// not offer to send the hike again.
    public var communitySubmissionID: String?

    /// The listing this hike's submission became, or `nil` while none has been
    /// seen. Beside a ``communitySubmissionID``, `nil` reads *waiting for
    /// review* and never *rejected*: a declined submission leaves nothing that
    /// says so.
    ///
    /// Remembered once seen and not asked again, which would cost a request at
    /// every opening of the hike, so a takedown leaves it stale until the hiker
    /// taps *Check Whether It's Still Live*
    /// (``CommunityPublicationCheck/liveness(of:transport:)``). Only the reset
    /// after that clears it, together with the submission
    /// (``CommunityPublicationCheck/forgetPublication(_:save:)``). The two are
    /// one answer about one submission, so whatever writes both does it in one
    /// commit. Mirrored for the reason the submission is.
    public var communityListingID: String?

    /// The public-database photo submission this hike's pictures were offered
    /// as, or `nil` if they never have been.
    ///
    /// A second pair of columns beside the two above, because both can be set
    /// at once: a hiker who published a walk adds its pictures later as a
    /// contribution to their own listing
    /// (``CommunityPhotoTarget/published(listingID:title:)``). Written once
    /// CloudKit has accepted the upload (``CommunityPhotoPublisher``), and
    /// mirrored, for the reasons ``communitySubmissionID`` is.
    public var communityPhotoSubmissionID: String?

    /// The published contribution this hike's photographs became, or `nil`
    /// while none has been seen, which reads *waiting for review* and never
    /// *rejected*, as ``communityListingID`` does.
    ///
    /// Written by ``CommunityContributionCheck`` alone, and cleared alongside
    /// ``communityPhotoSubmissionID`` whenever a second set is sent, so the two
    /// never describe different uploads.
    public var communityPhotoContributionID: String?

    /// The published listing this hike was imported from, or `nil` for a hike
    /// this hiker recorded or imported from a file. Kept so that the same
    /// shared hike is not imported twice and its walker can be credited.
    /// Mirrored, so that no device offers it again.
    public var importedFromListingID: String?

    /// Who walked this originally, for a hike imported from the community: a
    /// name typed into this app to be credited by. ``author`` is whatever a GPX
    /// file's `<author>` said, which is not this app's claim about anybody.
    public var importedAuthorName: String?

    // Optional metadata pulled from the GPX file.
    public var trackDescription: String?
    public var author: String?
    public var keywords: String?

    /// Metres of this route attributed to each ``TrailSurface``, keyed by the
    /// surface's raw value.
    ///
    /// Stored because working it out needs the trail graph of every region the
    /// route crosses, which can mean asking Overpass. Empty means "never
    /// analyzed", and opening the hike then measures it (the app's
    /// `Hike.needsTrailBreakdowns`).
    ///
    /// Kept until the route is edited: a newer build or graph does not measure
    /// them again. If either reads as never analyzed, both are measured again.
    public var surfaceMetersByCategory: [String: Double] = [:]

    /// Metres of this route attributed to each ``TrailDifficulty``, keyed by
    /// the grade's raw value. Stored, and measured again, as
    /// ``surfaceMetersByCategory`` is and together with it.
    public var difficultyMetersByGrade: [String: Double] = [:]

    /// What a 1.6 build's trail maker kept of how it drew this trail, as JSON,
    /// or `nil`: the stops, the ways chosen between them, the travel mode, and
    /// the submission the trail was last edited under while it was shared.
    ///
    /// The column stays for the 1.6 installs the owner keeps working, against
    /// *Schema and migration policy*. Its submission is the only record that a
    /// shared trail's listing shows a line the trail was since edited away
    /// from, which the app reads. Nothing writes it but *Edit Route*, which
    /// clears it, and that is what tells a 1.6 device not to reopen the line in
    /// its maker, which would route it afresh over the edit.
    public var drawnRouteData: Data?

    /// The line as it stood before *Edit Route* first changed it, or empty for
    /// a hike whose line was never edited: what *Revert to Original* puts back,
    /// on whichever device the hiker reverts on.
    ///
    /// The whole line, because an edit must never be the only copy of a walk.
    /// Written by the first edit and left alone by every later one, so a second
    /// edit cannot make the first permanent.
    ///
    /// External for the reason ``route`` is. Not ``rawRoute``, which is the
    /// unmatched trace of a recording and stays whole under an edit.
    @Attribute(.externalStorage) public var originalRoute: [RouteCoordinate] = []

    /// What an edited hike was before its line was edited, beside the line
    /// itself, as JSON, or `nil` for a hike never edited. Read through the
    /// app's `routeEdit`. One `Data` column, so that a later addition to it
    /// costs no schema change.
    public var routeEditData: Data?

    /// Photos taken or imported while this hike was open, newest last once read
    /// through ``orderedPhotos``.
    ///
    /// Metadata only. The pixels live on disk under ``HikePhotoStore``, because
    /// a SwiftData column is loaded whole whenever the row is touched. So they
    /// do not sync, by decision (*Settled decisions*), and a second device
    /// shows the photo as ``PhotoUnavailability/notOnThisDevice``.
    public var photos: [HikePhoto] = []

    /// Whether Wikimedia Commons has answered for this hike's line: the search
    /// a hike with no photographs makes the first time it is opened (the app's
    /// `HikeCommonsPhotos`). Set only once Commons has answered, finding
    /// photographs or none, so a first open without a signal asks again at the
    /// next.
    ///
    /// Mirrored, so a hike is asked about once across every device, and a
    /// reinstall does not bring back photographs the hiker deleted.
    public var commonsPhotosAsked: Bool = false

    // swiftlint:disable discouraged_optional_collection
    /// Every finished walk along this trail (``HikeWalk``). Here for the
    /// cascade, which takes the walks with the hike.
    ///
    /// Optional because CloudKit mirroring requires every relationship to be.
    /// The History segment reads ``HikeWalk/hikeID`` instead, so that a write
    /// to this row does not re-rank its query.
    @Relationship(deleteRule: .cascade, inverse: \HikeWalk.hike) public var walks: [HikeWalk]?

    /// Every place marked along this trail (``TrailPoint``), read in the order
    /// ``orderedPlaces`` gives. Optional for the reason above, and read through
    /// here, unlike ``walks``: no screen lists places across hikes.
    @Relationship(deleteRule: .cascade, inverse: \TrailPoint.hike) public var trailPoints: [TrailPoint]?
    // swiftlint:enable discouraged_optional_collection

    /// The resolved ``HikeLocalState``, remembered so repeated tile-ownership
    /// questions cost one fetch per hike.
    ///
    /// `@Transient` because it points into the *other* store, and a cross-store
    /// reference cannot be persisted. Dropped by ``Hike/deleteLocalState()``
    /// and by the attachment and deletion checks in
    /// ``Hike/resolveLocalState()``.
    @Transient public var cachedLocalState: HikeLocalState?

    /// How many times this instance's line has been replaced — read through
    /// ``lineRevision``, which says why it is not a column.
    @Transient private var lineReplacements = 0

    public init(
        title: String,
        distanceMeters: Double,
        id: UUID = UUID(),
        date: Date = .now,
        tintHex: String = "#1B7F3B",
        routeWidth: Double = 3,
        routeLinePatternID: String = RouteLinePattern.default.rawValue,
        routeBorderHex: String = RouteBorder.noneHex,
        route: [RouteCoordinate] = [],
        rawRoute: [RouteCoordinate] = [],
        isRecording: Bool = false,
        autoFollowEnabled: Bool = true,
        trackDescription: String? = nil,
        author: String? = nil,
        keywords: String? = nil,
        surfaceMetersByCategory: [String: Double] = [:],
        difficultyMetersByGrade: [String: Double] = [:],
        photos: [HikePhoto] = []
    ) {
        self.id = id
        self.title = title
        self.distanceMeters = distanceMeters
        self.date = date
        self.tintHex = tintHex
        self.routeWidth = routeWidth
        self.routeLinePatternID = routeLinePatternID
        self.routeBorderHex = routeBorderHex
        self.route = route
        durationSeconds = HikeRouteStatistics.duration(of: route)
        self.rawRoute = rawRoute
        self.isRecording = isRecording
        self.autoFollowEnabled = autoFollowEnabled
        self.trackDescription = trackDescription
        self.author = author
        self.keywords = keywords
        self.surfaceMetersByCategory = surfaceMetersByCategory
        self.difficultyMetersByGrade = difficultyMetersByGrade
        self.photos = photos
    }
}

// MARK: - The route

public extension Hike {
    /// Registers this route as an observation dependency without decoding its
    /// externally stored value.
    ///
    /// It says that something was saved, not that the line changed:
    /// ``lineRevision`` says that. Its one reader, a hike's screen
    /// (`ShownLine`), registers it to ask again whose read it takes its line
    /// from.
    func trackRouteChanges() {
        access(keyPath: \.route)
    }

    /// How many times this instance's line has been replaced through
    /// ``replaceRoute(with:)``. A reader of the line watches this and not
    /// ``route``.
    ///
    /// With a `@Query` live in a window, every save to the store, any context's
    /// and of any hike, refreshes every registered hike and notifies the
    /// observers of every persisted property, changed or not (measured on iOS
    /// 18.6 and 27). A registration on `route` therefore cannot tell a new line
    /// from a rename two rows down. This counter is `@Transient`, so it moves
    /// only when this context writes a line. A line another context saved is
    /// the app's to notice, from the store's history (`StoreHistoryCheck`).
    var lineRevision: Int {
        access(keyPath: \.lineRevision)
        return lineReplacements
    }

    /// Registers ``lineRevision`` as an observation dependency.
    func trackLineReplacements() {
        access(keyPath: \.lineRevision)
    }

    /// Replaces the route, and the duration stored from it, and moves
    /// ``lineRevision``: the one way to write ``route`` once the hike exists.
    /// The revision moves last, so whoever it notifies finds the new line
    /// already in place.
    func replaceRoute(with route: [RouteCoordinate]) {
        self.route = route
        durationSeconds = HikeRouteStatistics.duration(of: route)
        withMutation(keyPath: \.lineRevision) { lineReplacements &+= 1 }
    }
}

// MARK: - Device-local state

extension Hike {
    /// This hike's device-local record, or `nil` if this device has never
    /// stored anything for it. Resolved once and remembered, because
    /// ``StoredTileDeletionPlan`` asks every hike in the library.
    public var localState: HikeLocalState? { try? resolveLocalState() }

    /// The same record, with a sidecar fetch that failed thrown rather than
    /// read as "nothing stored". ``tileClaim()`` and recording ownership need
    /// the difference, because their answers authorize deletion; the
    /// passthroughs below do not make it.
    ///
    /// Resolving through here also warms the cache the passthroughs read, so a
    /// later fetch that fails cannot contradict a claim taken this way.
    public func resolveLocalState() throws -> HikeLocalState? {
        guard let modelContext else {
            cachedLocalState = nil
            return nil
        }
        if let cachedLocalState, !cachedLocalState.isDeleted,
           cachedLocalState.modelContext === modelContext {
            return cachedLocalState
        }
        // Rolling back an insertion detaches its model without marking it
        // deleted. A later write to that row would succeed only in memory.
        cachedLocalState = nil
        let found = try HikeLocalState.fetchExisting(for: id, in: modelContext)
        cachedLocalState = found
        return found
    }

    /// The same record, brought into existence by the first write.
    ///
    /// `nil`, which drops the write, for a hike with no context and when the
    /// sidecar fetch fails: a failed fetch is not a missing row, and creating
    /// one on it would fork the sidecar into two rows, of which a later read
    /// finds only one.
    private var mutableLocalState: HikeLocalState? {
        do {
            if let existing = try resolveLocalState() { return existing }
        } catch {
            return nil
        }
        guard let modelContext, isAttached,
              let created = try? HikeLocalState.forHike(id, in: modelContext) else { return nil }
        cachedLocalState = created
        return created
    }

    /// ``HikeLocalState/offlineDownloads``. This and the passthroughs below
    /// read and write this hike's ``HikeLocalState``, whose columns say what
    /// each is and why none of them syncs. A setter does nothing on a hike with
    /// no context.
    public var offlineDownloads: [OfflineDownloadRecord] {
        get { localState?.offlineDownloads ?? [] }
        set { mutableLocalState?.offlineDownloads = newValue }
    }

    public var autoSavedTileKeys: [String] {
        get { localState?.autoSavedTileKeys ?? [] }
        set { mutableLocalState?.autoSavedTileKeys = newValue }
    }

    public var walkInProgress: TrailWalkRecord? {
        get { localState?.walkInProgress }
        set { mutableLocalState?.walkInProgress = newValue }
    }

    /// Whether this device has claimed the recording through its own journal. A
    /// sidecar's mere existence proves nothing about that.
    public var ownsRecordingDraft: Bool {
        get { localState?.ownsRecordingDraft ?? false }
        set { mutableLocalState?.ownsRecordingDraft = newValue }
    }

    public var watchSessionID: UUID? {
        get { localState?.watchSessionID }
        set { mutableLocalState?.watchSessionID = newValue }
    }

    public var listOrder: Int? {
        get { localState?.listOrder }
        set { mutableLocalState?.listOrder = newValue }
    }

    public var climbMeters: Double? {
        get { localState?.climbMeters }
        set { mutableLocalState?.climbMeters = newValue }
    }

    public var descentMeters: Double? {
        get { localState?.descentMeters }
        set { mutableLocalState?.descentMeters = newValue }
    }

    public var elevationRouteRevision: String? {
        get { localState?.elevationRouteRevision }
        set { mutableLocalState?.elevationRouteRevision = newValue }
    }

    /// See ``pendingCommunityQueueing`` for when it still counts.
    public var unqueuedSubmissionID: String? {
        get { localState?.unqueuedSubmissionID }
        set { mutableLocalState?.unqueuedSubmissionID = newValue }
    }

    public var unqueuedPhotoSubmissionID: String? {
        get { localState?.unqueuedPhotoSubmissionID }
        set { mutableLocalState?.unqueuedPhotoSubmissionID = newValue }
    }

    /// Removes the sidecar, for a hike on its way out of the store. Explicit
    /// because nothing cascades between two stores, and a sidecar left behind
    /// would claim this hike's tiles forever.
    public func deleteLocalState() {
        guard let modelContext, let state = localState else { return }
        cachedLocalState = nil
        modelContext.delete(state)
    }
}

public extension Hike {
    /// Whether this hike is still part of a store, and so still worth writing
    /// to.
    ///
    /// Both halves are needed: `isDeleted` is true between `delete(_:)` and the
    /// save, then goes *back* to false once the save detaches the object, and
    /// from then on it is `modelContext` that is nil. A write to a detached
    /// model succeeds and persists nothing. `HikeAttachmentTests` pins this.
    var isAttached: Bool { !isDeleted && modelContext != nil }

    /// Whether this hike was in a store and has left it: deleted, with the save
    /// still to come, or detached by the save that deleted it.
    ///
    /// Not ``isAttached`` turned round: a hike never saved has no context
    /// either, but holds its values in memory and can be read. A detached
    /// hike's identifier keeps the store it came from, and a never-saved one's
    /// names none. Asked before reading the line of a hike with unsaved edits
    /// in place, because off a detached row a line traps
    /// (``resolveDecodedColumns()``).
    var hasLeftItsStore: Bool {
        isDeleted || (modelContext == nil && persistentModelID.storeIdentifier != nil)
    }

    /// Reads the columns SwiftData decodes on first read, other than the lines,
    /// so that a hike about to be deleted still answers them once the save has
    /// detached it.
    ///
    /// Off a detached hike a decoded column traps ("detached from a context
    /// without resolving attribute faults") unless it was read since the hike's
    /// last save. So call this after any save of the hike's own changes and
    /// just before the delete: the hike's screen is drawn once more after the
    /// deletion is saved, as the pop takes it away.
    ///
    /// The lines are left out, because decoding one belongs off the main actor.
    /// Their readers ask ``isAttached`` first, or ``hasLeftItsStore``.
    /// `HikeDecodedColumnTests` holds this list to the schema: a new decoded
    /// column is added here or is a line.
    func resolveDecodedColumns() {
        _ = photos
        _ = surfaceMetersByCategory
        _ = difficultyMetersByGrade
    }

    /// The persisted flag covers normal recording and recovery. The recorder's
    /// current ID bridges the short window after the finished route is saved
    /// but before shared-state and journal cleanup release ownership.
    func belongsToActiveRecording(currentHikeID: UUID?) -> Bool {
        isRecording || id == currentHikeID
    }

    /// A draft whose `isRecording` flag no journal on this device stands
    /// behind.
    ///
    /// `isRecording` is mirrored and ``ownsRecordingDraft`` is not, so a draft
    /// can arrive from CloudKit, onto a second device or a reinstalled app,
    /// with the flag set and no claim.
    /// `HikeRecorder.deleteOrphanedRecordingHikes()` must not sweep one,
    /// because another phone may be recording into it right now. So the hikes
    /// list offers the choice by hand
    /// (``canBeDeletedFromLibrary(currentHikeID:)``).
    func isAbandonedRecordingDraft(currentHikeID: UUID?) -> Bool {
        isRecording && id != currentHikeID && !ownsRecordingDraft
    }

    /// Whether the hikes list may offer to delete this row.
    ///
    /// Not the inverse of ``belongsToActiveRecording(currentHikeID:)``, which
    /// is true of an abandoned draft too, and nothing else can remove one of
    /// those. Reads ``ownsRecordingDraft``, a fetch, only once `isRecording` is
    /// already true.
    func canBeDeletedFromLibrary(currentHikeID: UUID?) -> Bool {
        guard belongsToActiveRecording(currentHikeID: currentHikeID) else {
            return true
        }
        return isAbandonedRecordingDraft(currentHikeID: currentHikeID)
    }
}

public extension Hike {
    /// Adds complete or partial bulk coverage without accumulating redundant
    /// records for repeated attempts at the same provider and depth.
    ///
    /// A complete record supersedes every other at its provider and depth, one
    /// planned over an older line included. A partial one is redundant only
    /// against a complete record planned over the same
    /// ``OfflineDownloadRecord/footprint``: after the trail is redrawn, the new
    /// line's first tiles lie outside the old grid, and dropping them would
    /// leave tiles on disk that nothing claims.
    func mergeOfflineDownload(_ record: OfflineDownloadRecord) {
        let matches: (OfflineDownloadRecord) -> Bool = { existing in
            existing.providerID == record.providerID
                && existing.maxZoom == record.maxZoom
        }

        if record.savedTileKeys.isEmpty {
            offlineDownloads.removeAll(where: matches)
            offlineDownloads.append(record)
            return
        }

        let covered = offlineDownloads.contains { existing in
            matches(existing) && existing.savedTileKeys.isEmpty && existing.footprint == record.footprint
        }
        if covered { return }

        var mergedKeys = Set(record.savedTileKeys)
        offlineDownloads.removeAll { existing in
            guard matches(existing), !existing.savedTileKeys.isEmpty else { return false }
            mergedKeys.formUnion(existing.savedTileKeys)
            return true
        }
        offlineDownloads.append(
            OfflineDownloadRecord(
                providerID: record.providerID,
                maxZoom: record.maxZoom,
                savedTileKeys: mergedKeys.sorted(),
                // The latest run's box: it decides only which complete record
                // later makes the union redundant, since keys are exact
                // whatever box they were planned from.
                footprint: record.footprint
            )
        )
    }
}
