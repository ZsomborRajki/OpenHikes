//
//  Hike.swift
//  OpenHikesData
//
//  A recorded or imported hike, persisted with SwiftData and backing the Hikes list.
//

import Foundation
import SwiftData

@Model
public final class Hike {
    /// Each serves a query on that one column: one hike by `id`, the hikes list
    /// by `date`, the launch sweep for orphaned drafts by `isRecording`. A
    /// compound index serves only a prefix of its columns. No `#Unique` on
    /// `id`: CloudKit mirroring forbids one, and it would turn a second hike
    /// with the same id into a silent upsert that loses the first.
    #Index<Hike>([\.id], [\.date], [\.isRecording])

    // Every stored column below is mirrored to the hiker's other devices, and
    // every non-optional one needs an inline default: CloudKit mirroring
    // refuses to open a store whose mandatory attributes cannot be backfilled,
    // and the launch fails.

    public var id = UUID()
    public var title: String = ""
    public var distanceMeters: Double = 0
    /// Seconds from the route's first stamped point to its last, by the rule
    /// ``HikeRouteStatistics/duration`` follows, or `nil` for a route whose
    /// clock never ran: a drawn trail, a GPX without timestamps.
    ///
    /// Stored so that Siri, Spotlight and the widget's catalogue need not
    /// decode every ``route`` for it, and written only with the route. A row
    /// saved before the column existed reads as having no clock, and nothing
    /// converts it.
    public private(set) var durationSeconds: Double?
    /// Activity date — the GPX start time when available, otherwise the import date.
    public var date = Date.distantPast
    /// Route tint, stored as "#RRGGBB" or "#RRGGBBAA". The alpha is used only for
    /// the map polyline; other UI reads ``tintOpaque``.
    public var tintHex: String = "#1B7F3B"
    /// Map polyline width, in points.
    public var routeWidth: Double = 3
    /// ``RouteLinePattern``'s stable string id rather than the enum, so that an
    /// unknown value degrades to the default instead of failing to decode.
    public var routeLinePatternID: String = RouteLinePattern.default.rawValue
    /// The outline around the map polyline (``RouteBorder``), stored like
    /// ``tintHex``. Empty until the hiker picks one, which the app draws in the
    /// border that stands off the map. "No border" is a colour faded to zero
    /// opacity.
    public var routeBorderHex: String = ""
    /// The ordered track points. External so that mirroring carries them as a
    /// `CKAsset`: a day's recording is some twenty thousand points, a couple of
    /// megabytes encoded, and a `CKRecord`'s own fields have to stay under one,
    /// or the longest hikes silently fail to sync.
    ///
    /// The setter is private so that the compiler holds every later writer to
    /// ``replaceRoute(with:)``.
    @Attribute(.externalStorage) public private(set) var route: [RouteCoordinate] = []
    /// A name the hiker chose over the GPS or import-derived ``title``, or
    /// `nil`.
    public var customName: String?

    /// The unmatched GPS trace when trail matching moved a recorded route, and
    /// empty otherwise. External for the reason ``route`` is.
    @Attribute(.externalStorage) public var rawRoute: [RouteCoordinate] = []
    /// True while this row is the draft of a recording under way. The route
    /// stays empty until Stop: the fixes live in this device's `TrackJournal`
    /// until then.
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
    /// was never shared from this account. Written once CloudKit has accepted
    /// the upload, or may have (``HikeLocalState/unansweredUpload``). It says
    /// *sent* and never *published*: only ``communityListingID`` can say that.
    ///
    /// Mirrored, as the three below are, because sharing is an act of the
    /// account: a second device must not offer to send the hike again.
    public var communitySubmissionID: String?

    /// The listing that submission became, or `nil` while none has been seen,
    /// which reads *waiting for review* and never *rejected*: a declined
    /// submission is gone, and leaves nothing that says why.
    ///
    /// Not asked again once seen, which would cost a request at every opening
    /// of the hike, so a takedown leaves it stale until the hiker taps *Check
    /// Whether It's Still Live*. Only the reset after that clears it, together
    /// with the submission (``CommunityPublicationCheck``). The reset after
    /// *Check Whether It's Still Waiting* clears the submission alone
    /// (``CommunityWaitingCheck``). The two are one answer about one
    /// submission, so whatever writes both does it in one commit.
    public var communityListingID: String?

    /// The photo submission this hike's pictures were offered as, or `nil`. A
    /// second pair of columns, because both can be set at once: a hiker who
    /// published a walk adds its pictures later as a contribution to their own
    /// listing (``CommunityPhotoTarget/published(listingID:title:)``).
    public var communityPhotoSubmissionID: String?

    /// The published contribution those pictures became, or `nil` while none
    /// has been seen, read as ``communityListingID`` is. Cleared whenever a
    /// second set is sent, so that the pair never describes two different
    /// uploads.
    public var communityPhotoContributionID: String?

    /// The published listing this hike was imported from, or `nil`: what keeps
    /// any of the hiker's devices from importing it twice, and credits its
    /// walker.
    public var importedFromListingID: String?

    /// Who walked an imported community hike originally: a name typed into this
    /// app to be credited by. ``author`` is whatever a GPX file's `<author>`
    /// said, which is not this app's claim about anybody.
    public var importedAuthorName: String?

    // Optional metadata pulled from the GPX file.
    public var trackDescription: String?
    public var author: String?
    public var keywords: String?

    /// Metres of this route on each ``TrailSurface``, keyed by its raw value.
    /// Stored because working it out needs the trail graph of every region the
    /// route crosses, which can mean asking Overpass.
    ///
    /// Empty means never analyzed. If this or ``difficultyMetersByGrade`` reads
    /// so, opening the hike measures both (the app's
    /// `Hike.needsTrailBreakdowns`). Otherwise they are kept until the route is
    /// edited, and a newer build or graph does not measure them again.
    public var surfaceMetersByCategory: [String: Double] = [:]

    /// The same for each ``TrailDifficulty``, keyed by the grade's raw value.
    public var difficultyMetersByGrade: [String: Double] = [:]

    /// What a 1.6 build's trail maker kept of how it drew this trail, as JSON,
    /// or `nil`: the stops, the ways chosen between them, the travel mode, and
    /// the submission the trail was last edited under while it was shared.
    ///
    /// The column stays for the 1.6 installs the owner keeps working, against
    /// *Schema and migration policy*. The app reads its submission, the only
    /// record that a shared trail's listing shows a line since edited away
    /// from. Nothing writes it but *Edit Route*, which clears it: that tells a
    /// 1.6 device not to reopen the line in its maker, which would route it
    /// afresh over the edit.
    public var drawnRouteData: Data?

    /// What *Revert to Original* puts back, on whichever device: the whole line
    /// as it stood before *Edit Route* first changed it, because an edit must
    /// never be the only copy of a walk. Empty for a line never edited. Only
    /// the first edit writes it, or a second would make the first permanent.
    ///
    /// External for the reason ``route`` is. Not ``rawRoute``, which is the
    /// unmatched trace of a recording and stays whole under an edit.
    @Attribute(.externalStorage) public var originalRoute: [RouteCoordinate] = []

    /// The app's `RouteEdit` as JSON, or `nil` for a hike never edited. One
    /// `Data` column, so that a later addition to it costs no schema change.
    public var routeEditData: Data?

    /// Read in order through ``orderedPhotos``. Metadata only: the pixels live
    /// on disk under ``HikePhotoStore``, because a SwiftData column is loaded
    /// whole whenever the row is touched. They do not sync, by decision
    /// (*Settled decisions*).
    public var photos: [HikePhoto] = []

    /// Whether Wikimedia Commons has answered for this hike's line, with
    /// photographs or with none (the app's `HikeCommonsPhotos`). A first open
    /// without a signal leaves it false, and the next one asks again. Mirrored,
    /// so a hike is asked about once across every device, and a reinstall does
    /// not bring back photographs the hiker deleted.
    public var commonsPhotosAsked: Bool = false

    // swiftlint:disable discouraged_optional_collection
    /// Every finished walk along this trail. Here for the cascade, which takes
    /// the walks with the hike: the History segment reads ``HikeWalk/hikeID``
    /// instead, so that a write to this row does not re-rank its query.
    /// Optional because CloudKit mirroring requires every relationship to be.
    @Relationship(deleteRule: .cascade, inverse: \HikeWalk.hike) public var walks: [HikeWalk]?

    /// Every place marked along this trail, read through ``orderedPlaces``.
    /// Optional for the reason above.
    @Relationship(deleteRule: .cascade, inverse: \TrailPoint.hike) public var trailPoints: [TrailPoint]?
    // swiftlint:enable discouraged_optional_collection

    /// The resolved ``HikeLocalState``, remembered because
    /// ``StoredTileDeletionPlan`` asks every hike in the library. `@Transient`
    /// because it points into the *other* store, and a cross-store reference
    /// cannot be persisted.
    @Transient public var cachedLocalState: HikeLocalState?

    /// Read through ``lineRevision``, which says why it is not a column.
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
    /// externally stored value. It says that something was saved, not that the
    /// line changed: ``lineRevision`` says that.
    func trackRouteChanges() {
        access(keyPath: \.route)
    }

    /// How many times this instance's line has been replaced through
    /// ``replaceRoute(with:)``. A reader of the line watches this and not
    /// ``route``.
    ///
    /// With a `@Query` live in a window, every save to the store, any context's
    /// and of any hike, notifies the observers of every persisted property of
    /// every registered hike, changed or not (measured on iOS 18.6 and 27). A
    /// registration on `route` therefore cannot tell a new line from a rename
    /// two rows down. This counter is `@Transient`, so it moves only when this
    /// context writes a line. A line another context saved is the app's to
    /// notice, from the store's history (`StoreHistoryCheck`).
    var lineRevision: Int {
        access(keyPath: \.lineRevision)
        return lineReplacements
    }

    func trackLineReplacements() {
        access(keyPath: \.lineRevision)
    }

    /// The one way to write ``route`` once the hike exists, and
    /// ``durationSeconds`` with it. The revision moves last, so whoever it
    /// notifies finds the new line already in place.
    func replaceRoute(with route: [RouteCoordinate]) {
        self.route = route
        durationSeconds = HikeRouteStatistics.duration(of: route)
        withMutation(keyPath: \.lineRevision) { lineReplacements &+= 1 }
    }
}

// MARK: - Device-local state

extension Hike {
    /// `nil` if this device has never stored anything for this hike.
    public var localState: HikeLocalState? { try? resolveLocalState() }

    /// ``localState``, with a failed fetch thrown rather than read as "nothing
    /// stored". ``tileClaim()`` and recording ownership need the difference,
    /// because their answers authorize deletion.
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

    /// The same record, brought into existence by the first write. `nil`, which
    /// drops the write, for a hike with no context, and when the fetch fails
    /// (``HikeLocalState/forHike(_:in:)`` says why).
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

    /// This and the passthroughs below read and write this hike's
    /// ``HikeLocalState``, whose columns say what each is and why none of them
    /// syncs. A setter does nothing on a hike with no context.
    public var autoSavedTileKeys: [String] {
        get { localState?.autoSavedTileKeys ?? [] }
        set { mutableLocalState?.autoSavedTileKeys = newValue }
    }

    public var walkInProgress: TrailWalkRecord? {
        get { localState?.walkInProgress }
        set { mutableLocalState?.walkInProgress = newValue }
    }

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

    public var unqueuedSubmissionID: String? {
        get { localState?.unqueuedSubmissionID }
        set { mutableLocalState?.unqueuedSubmissionID = newValue }
    }

    public var unqueuedPhotoSubmissionID: String? {
        get { localState?.unqueuedPhotoSubmissionID }
        set { mutableLocalState?.unqueuedPhotoSubmissionID = newValue }
    }

    public var unansweredUpload: UnansweredCommunityUpload? {
        get { localState?.unansweredUpload }
        set { mutableLocalState?.unansweredUpload = newValue }
    }

    public var unansweredPhotoUpload: UnansweredCommunityUpload? {
        get { localState?.unansweredPhotoUpload }
        set { mutableLocalState?.unansweredPhotoUpload = newValue }
    }

    /// For a hike on its way out of the store. Explicit because nothing
    /// cascades between two stores, and a sidecar left behind would claim this
    /// hike's tiles forever.
    public func deleteLocalState() {
        guard let modelContext, let state = localState else { return }
        cachedLocalState = nil
        modelContext.delete(state)
    }
}

public extension Hike {
    /// Whether this hike is still part of a store. A write to a detached model
    /// succeeds and persists nothing.
    ///
    /// Both halves are needed: `isDeleted` is true between `delete(_:)` and the
    /// save, then goes *back* to false once the save detaches the object, and
    /// from then on it is `modelContext` that is nil. `HikeAttachmentTests`
    /// pins this.
    var isAttached: Bool { !isDeleted && modelContext != nil }

    /// Whether this hike was in a store and has left it: deleted, with the save
    /// still to come, or detached by it. Asked before reading the line of a
    /// hike with unsaved edits in place, because off a detached row a line
    /// traps (``resolveDecodedColumns()``).
    ///
    /// Not ``isAttached`` turned round: a hike never saved has no context
    /// either, but holds its values in memory and can be read. A detached
    /// hike's identifier keeps the store it came from, and a never-saved one's
    /// names none.
    var hasLeftItsStore: Bool {
        isDeleted || (modelContext == nil && persistentModelID.storeIdentifier != nil)
    }

    /// Reads the columns SwiftData decodes on first read, so that a hike about
    /// to be deleted still answers them once the save has detached it: its
    /// screen is drawn once more after that, as the pop takes it away.
    ///
    /// Off a detached hike a decoded column traps ("detached from a context
    /// without resolving attribute faults") unless it was read since the hike's
    /// last save. So call this after any save of the hike's own changes and
    /// just before the delete.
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

    /// The persisted flag covers recording and recovery. The recorder's current
    /// ID bridges the short window after the finished route is saved but before
    /// shared-state and journal cleanup release ownership.
    func belongsToActiveRecording(currentHikeID: UUID?) -> Bool {
        isRecording || id == currentHikeID
    }

    /// A draft whose `isRecording` flag no journal on this device stands
    /// behind. The flag is mirrored and ``ownsRecordingDraft`` is not, so one
    /// can arrive from CloudKit, onto a second device or a reinstalled app.
    ///
    /// `HikeRecorder.deleteOrphanedRecordingHikes()` must not sweep one,
    /// because another phone may be recording into it right now. So the hikes
    /// list offers the choice by hand.
    func isAbandonedRecordingDraft(currentHikeID: UUID?) -> Bool {
        isRecording && id != currentHikeID && !ownsRecordingDraft
    }

    /// Whether the hikes list may offer to delete this row. Not the inverse of
    /// ``belongsToActiveRecording(currentHikeID:)``, which is true of an
    /// abandoned draft too, and nothing else can remove one. Reads
    /// ``ownsRecordingDraft``, a fetch, only once `isRecording` is already
    /// true.
    func canBeDeletedFromLibrary(currentHikeID: UUID?) -> Bool {
        guard belongsToActiveRecording(currentHikeID: currentHikeID) else {
            return true
        }
        return isAbandonedRecordingDraft(currentHikeID: currentHikeID)
    }
}
