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
    /// Backs the three shapes of query this model actually receives, so none
    /// of them is a table scan:
    ///
    /// - `\.id` — the identity lookup. `OpenHikesView.restoreLastSelectedHike()`,
    ///   `BackgroundTrailTracker` and `HikeRecorder.existingHike(sessionID:)`
    ///   all fetch a single row by it.
    /// - `\.date` — the hikes list, which is `@Query(sort: \Hike.date, order:
    ///   .reverse)` and is re-sorted on every insert.
    /// - `\.isRecording` — `deleteOrphanedRecordingHikes()`, which runs at
    ///   launch and has to find the drafts among every hike ever saved.
    ///
    /// Separate single-column indexes rather than one compound: these are
    /// three unrelated questions, and a compound index only serves a prefix of
    /// its own columns.
    ///
    /// Deliberately no `#Unique<Hike>([\.id])`, though the column is one. A
    /// uniqueness constraint turns inserting an existing id into a silent
    /// upsert, which would convert a duplicate-id bug from two visible rows
    /// into one row and lost data — and it is the kind of constraint that can
    /// refuse to open a store that already violates it, making every saved
    /// hike unavailable. The code already treats the id as unique by looking
    /// a hike up before creating one.
    /// CloudKit mirroring forbids one outright, so this is now settled rather
    /// than merely chosen.
    #Index<Hike>([\.id], [\.date], [\.isRecording])

    // Every non-optional column below carries an inline default, and now has
    // to: CloudKit mirroring refuses to open a store whose mandatory
    // attributes cannot be backfilled, and says so by failing to launch. The
    // values are placeholders for a row that is always fully initialised by
    // ``init(title:distanceMeters:)`` — nothing reads them.

    /// Stable identity, also used to key the route drawn on the map.
    public var id = UUID()
    public var title: String = ""
    /// Total route length, in meters.
    public var distanceMeters: Double = 0
    /// Seconds from the route's first stamped point to its last, or `nil` for
    /// a route whose clock never ran: a drawn trail, a GPX without
    /// timestamps. The hike's *Duration*, by the rule
    /// ``HikeRouteStatistics/duration`` follows.
    ///
    /// Stored so that a read wanting only this need not decode ``route``,
    /// which is external storage read whole. Siri, Spotlight and the widget's
    /// catalogue want it for every finished hike, and decoding a library of
    /// long recordings to find two stamps apiece was most of what that read
    /// cost (#1025). Written with the route and nowhere else, by the
    /// initializer and ``replaceRoute(with:)``, so the two cannot describe
    /// different lines.
    ///
    /// Mirrored, so a hike that arrives from another device brings the figure
    /// its route was saved with. A row saved before this column existed reads
    /// as having no clock, and nothing converts it: AGENTS.md *Schema and
    /// migration policy*.
    public private(set) var durationSeconds: Double?
    /// Activity date — the GPX start time when available, otherwise the import date.
    public var date = Date.distantPast
    /// Route tint, stored as "#RRGGBB" or "#RRGGBBAA". The alpha is used only for
    /// the map polyline; other UI reads ``tintOpaque``.
    public var tintHex: String = "#1B7F3B"
    /// Map polyline width, in points.
    public var routeWidth: Double = 3
    /// How the map draws this route's line — see ``RouteLinePattern``. Stored
    /// as its stable string id (like ``tintHex``) rather than as an enum, so an
    /// unrecognised value degrades to the default instead of failing to decode.
    public var routeLinePatternID: String = RouteLinePattern.default.rawValue
    /// The colour of the outline drawn around the map polyline — see
    /// ``RouteBorder``. Stored like ``tintHex``, and empty until the hiker
    /// picks one, which the app draws in its default border, opaque black.
    /// "No border" is a colour faded to zero opacity.
    public var routeBorderHex: String = ""
    /// SF Symbol shown in the row's colored circle.
    public var symbol: String = "figure.hiking"
    /// Ordered track points making up the route.
    ///
    /// Stored externally so mirroring carries it as a `CKAsset` rather than as
    /// a record field: a day's recording is some twenty thousand points, which
    /// is a couple of megabytes encoded, and a `CKRecord`'s fields have to add
    /// up to less than one. Without this the longest hikes — the ones most
    /// worth keeping — are exactly the ones that would silently fail to sync.
    ///
    /// Written through ``replaceRoute(with:)`` once the hike exists, which
    /// keeps ``durationSeconds`` describing it. The setter is private so that
    /// the compiler holds every writer to that, the app's and the suites'
    /// alike.
    @Attribute(.externalStorage) public private(set) var route: [RouteCoordinate] = []
    /// A user-chosen name that overrides the GPS/import-derived ``title``.
    /// `nil` means no override is set and the original title is displayed.
    public var customName: String?

    /// The unmatched GPS trace when trail matching moved a recorded route.
    /// Imported hikes and recordings that stayed raw leave this empty.
    ///
    /// External for the same reason ``route`` is: it is the same size and
    /// travels the same way.
    @Attribute(.externalStorage) public var rawRoute: [RouteCoordinate] = []
    /// True while this row is the durable draft owned by an active recording.
    /// The route stays empty until Stop finalizes the draft in place: the
    /// fixes live in this device's `TrackJournal` and the recorder's memory,
    /// and the only recording write to ``route`` is the one that finalizes.
    ///
    /// Mirrored along with everything else, so a second device sees the draft
    /// itself — a hike with no line yet, carrying this flag and whatever
    /// places and photographs were added to it on the way — but never a line
    /// being drawn. That is the price of letting SwiftData own sync: there is
    /// no hook to hold a row back. The mirrored flag proves nothing about
    /// ownership, which is why cleanup asks ``ownsRecordingDraft``.
    public var isRecording: Bool = false

    /// Whether Follow This Trail shows the live position while browsing and
    /// allows a matched fix to start a new walk. An existing walk keeps its
    /// own phase when this changes. The persisted column name stays stable.
    public var autoFollowEnabled: Bool = true

    /// The public-database submission this hike was shared as, or `nil` if it
    /// has never been shared from this account.
    ///
    /// Written only once CloudKit has accepted the upload — see
    /// ``CommunityPublisher/share(_:authorName:transport:excludingPhotos:store:line:save:)``, where
    /// the ordering is the contract rather than an implementation detail.
    ///
    /// It says *sent*, and deliberately not *published*. A submission waits
    /// for a human to review it, and this alone can never say whether one
    /// has — see ``communityListingID``, which is the field that can, and
    /// only once a reviewer has published something. Nothing may read *this*
    /// one as a claim that the hike is live.
    ///
    /// Mirrored along with the rest of the row, which is the right side to err
    /// on: sharing is an account-level act, so a second device should know the
    /// hiker already sent this trail rather than offering to send it again.
    /// Optional, as every mirrored column that can be absent must be.
    public var communitySubmissionID: String?

    /// The published listing this hike's submission became, or `nil` while it
    /// is still waiting — or was never shared, or was refused.
    ///
    /// **Those three are not distinguishable here, and the UI must not pretend
    /// otherwise.** A `nil` beside a non-`nil` ``communitySubmissionID`` means
    /// only "no listing has been seen for this submission yet": a reviewer who
    /// has not looked, and a reviewer who looked and declined, leave exactly
    /// the same absence. So the screen says *waiting for review* and never
    /// *rejected*, because the second would be a claim about a decision this
    /// app has no way to observe.
    ///
    /// Written by ``CommunityPublicationCheck``, which asks the one question
    /// the schema can answer: is there a listing pointing at this submission?
    /// That query needs ``CommunitySchema/Listing/submission`` to be QUERYABLE
    /// in the Console — the one index this field costs.
    ///
    /// One-way *by itself*, and for a given submission. Once a listing has
    /// been seen it is remembered and never re-checked on its own, so a hike
    /// that has gone live stays live on this screen even offline. A takedown
    /// therefore leaves this stale until somebody asks, which is the cheap
    /// direction to be wrong in: the alternative is a request per detail-open
    /// forever, against a shared quota, to keep a badge honest.
    ///
    /// What that argument was worth changed when *Share Again* went, because
    /// the staleness stopped being only a badge. A hike that reads published
    /// aims ``CommunityPhotoTarget/published(listingID:title:)`` at this
    /// column, and is refused as a retread if the same walk is recorded again
    /// — so a hike whose listing is gone had, for a while, no way back to the
    /// list at all. The clause that made the badge cheap to be wrong about —
    /// *the hiker finds out the moment they open the hike itself* — is exactly
    /// what stopped being true: there is no listing left to open.
    ///
    /// So the re-check is deliberate rather than automatic.
    /// ``CommunityPublicationCheck/liveness(of:transport:)`` spends one
    /// request when the hiker asks for one, and
    /// ``CommunityPublicationCheck/forgetPublication(_:save:)`` clears this
    /// column and ``communitySubmissionID`` together once they confirm. Behind
    /// a confirmation because the query is eventually consistent: a `nil` that
    /// arrived a moment early would otherwise silently un-publish a live hike
    /// and let a second copy be sent, which is the duplicate the whole gate
    /// exists to refuse.
    ///
    /// The one thing that does clear it is a second share of the same hike,
    /// which makes a second submission — see
    /// ``CommunityPublisher/share(_:authorName:transport:excludingPhotos:store:line:save:)``.
    /// This column and ``communitySubmissionID`` are read together as one
    /// answer about one submission, so a new submission arrives with no
    /// listing known for it yet, and the two are written in the same commit so
    /// they cannot be seen describing two different sends.
    ///
    /// Mirrored for the reason ``communitySubmissionID`` is: publication is an
    /// account-level fact, and a second device should not offer to share a
    /// trail that is already live.
    public var communityListingID: String?

    /// The public-database photo submission this hike's pictures were offered
    /// as, or `nil` if they never have been.
    ///
    /// The contribution half of the two columns above, and it is deliberately
    /// a *second pair* rather than a reuse of the first. The two states are
    /// read by different controls and mean different things, and one pair of
    /// columns holding either would make *sent for review* ambiguous about
    /// what had been sent.
    ///
    /// **Both pairs can be set at once, and that is the ordinary case for a
    /// hike somebody keeps adding to.** This used to say a hike could be in
    /// only one of the two conversations, on the reasoning that a hike whose
    /// route was published is not a hike whose photographs went onto somebody
    /// else's. What that missed is the hiker who publishes a walk and then
    /// comes home with the pictures: the trail they want to add to is their
    /// own, already live, and a submission cannot be amended — so the
    /// photographs go on as a contribution to it, and this pair is where that
    /// contribution is remembered. See
    /// ``CommunityPhotoTarget/published(listingID:title:)``.
    ///
    /// Written only once CloudKit has accepted the upload, the ordering
    /// ``CommunityPhotoPublisher/contribute(_:to:authorName:transport:excludingPhotos:store:save:)``
    /// treats as a contract for the reason ``CommunityPublisher`` does.
    ///
    /// Mirrored along with the rest of the row, like the two above and for the
    /// same reason: contributing is an account-level act, so a second device
    /// should know these pictures have already gone.
    public var communityPhotoSubmissionID: String?

    /// The published contribution this hike's photographs became, or `nil`
    /// while they are still waiting — or were never sent, or were declined.
    ///
    /// Not distinguishable, exactly as ``communityListingID`` is not, and for
    /// the identical reason: a decline leaves no record, so the absence covers
    /// a reviewer who has not looked and one who said no. The screen says
    /// *waiting for review* and never *rejected*.
    ///
    /// Written by ``CommunityContributionCheck`` and by nothing else, and
    /// cleared alongside ``communityPhotoSubmissionID`` whenever a second set
    /// is sent, so the two are never seen describing different uploads.
    public var communityPhotoContributionID: String?

    /// The published listing this hike was imported from, or `nil` for a hike
    /// this hiker recorded or imported from a file.
    ///
    /// Kept so the same shared hike is not imported twice — the community list
    /// shows what is already in the library rather than offering it again —
    /// and so the detail screen can credit whoever walked it first. Mirrored
    /// for the same reason ``communitySubmissionID`` is.
    public var importedFromListingID: String?

    /// Who walked this originally, for a hike imported from the community.
    ///
    /// Separate from ``author``, which is whatever a GPX file's `<author>`
    /// element said and is therefore not this app's claim about anybody. This
    /// one is a name a person typed into this app in order to be credited by
    /// it.
    public var importedAuthorName: String?

    // Optional metadata pulled from the GPX file.
    public var trackDescription: String?
    public var author: String?
    public var keywords: String?

    /// Metres of this route attributed to each ``TrailSurface``, keyed by the
    /// surface's raw value.
    ///
    /// Persisted rather than derived on demand because producing it needs the
    /// OSM trail graph for every region the route crosses, which for an
    /// imported hike means going to Overpass. Storing the answer keeps
    /// re-opening a hike free, and keeps casual browsing from turning into
    /// repeated requests against a volunteer-run API.
    ///
    /// Empty means "never analyzed", which is what opening the hike triggers —
    /// see the app's `Hike.needsTrailBreakdowns`, which ``HikeDetailView``'s
    /// `loadTrailBreakdowns()` asks.
    ///
    /// Kept while both breakdowns are stored, so a hike analyzed by an older
    /// build, or against an older trail graph, keeps those figures until the
    /// trail maker edits its route or its data is reset. Nothing converts them
    /// on upgrade, which is AGENTS.md *Schema and migration policy*: existing
    /// data is resettable. If either breakdown reads as never analyzed, both
    /// are measured again.
    public var surfaceMetersByCategory: [String: Double] = [:]

    /// Metres of this route attributed to each ``TrailDifficulty``, keyed by
    /// the grade's raw value.
    ///
    /// Persisted for the same reason as ``surfaceMetersByCategory``: producing
    /// it requires the OSM graph for every region the route crosses. Empty
    /// means "never analyzed", and the two are kept, or measured again,
    /// together: see that one.
    public var difficultyMetersByGrade: [String: Double] = [:]

    /// What a 1.6 build's trail maker kept of how it drew this trail, as
    /// JSON, or `nil`: the stops, the ways chosen between them, the travel
    /// mode, and the submission the trail was last edited under while it was
    /// shared.
    ///
    /// Nothing writes it any more but *Edit Route*, which clears it. This
    /// build's maker saves a line and nothing of how it was drawn, the
    /// owner's decision. The column stays for the 1.6 installs the owner
    /// keeps working, against *Schema and migration policy*, for two reasons.
    /// Its submission is the only record that a shared trail's listing shows
    /// a line the trail was since edited away from, which the app reads.
    /// And clearing it is what tells a 1.6 device that the line is no longer
    /// one to reopen in its maker, which would route it afresh over the
    /// edit.
    public var drawnRouteData: Data?

    /// The line as it stood before *Edit Route* first trimmed it, or empty
    /// for a hike whose line was never edited: what *Revert to Original* puts
    /// back, on whichever device the hiker reverts on.
    ///
    /// The whole line rather than the cut that was made, because an edit must
    /// never be the only copy of a walk: ``route`` is what every reader
    /// draws, measures and exports, so the edit goes there, and what it took
    /// away stays here. Written by the first edit and left alone by every
    /// later one, so a second trim cannot make the first one permanent.
    ///
    /// External for the reason ``route`` is: it is the same size and travels
    /// the same way. ``rawRoute`` is not this: that is the unmatched GPS
    /// trace of a recording the matcher moved, and it stays whole under an
    /// edit.
    @Attribute(.externalStorage) public var originalRoute: [RouteCoordinate] = []

    /// What an edited hike was before its line was edited, beside the line
    /// itself, as JSON, or `nil` for a hike never edited — read through the
    /// app's `routeEdit`. One `Data` column of JSON rather than a column per
    /// field: it crosses CloudKit as a single field, and a later addition to
    /// it costs no schema change.
    public var routeEditData: Data?

    /// Photos taken or imported while this hike was open, newest last once
    /// read through ``orderedPhotos``.
    ///
    /// Metadata only — a few dozen bytes each. The pixels live on disk under
    /// ``HikePhotoStore``, because a SwiftData column is loaded whole whenever
    /// the row is touched and a walk's worth of captures in one would be paid
    /// for by the hikes list.
    ///
    /// Which is also why a photo's pixels do not sync, and deliberately do
    /// not: mirroring carries this column and nothing else, so a second device
    /// receives the metadata and finds no file behind it — see *Settled
    /// decisions* in the repository instructions for what was weighed and what
    /// it would cost to change.
    ///
    /// That state is answered rather than hidden.
    /// ``HikePhotoStore/hasImage(for:)`` is what ``HikePhotoLoader`` asks once
    /// a decode has come back empty, and ``PhotoUnavailability/notOnThisDevice``
    /// is what the gallery tile, the map callout and the viewer each say about
    /// it.
    public var photos: [HikePhoto] = []

    /// Whether Wikimedia Commons has answered for this hike's line: the
    /// search a hike with no photographs makes the first time its screen is
    /// opened, which copies what it finds into ``photos``. Set only once
    /// Commons has answered, finding photographs or none, so a first open
    /// without a signal asks again at the next.
    ///
    /// Mirrored rather than device-local, so a hike is asked about once
    /// across every device it reaches, and a reinstall does not bring back
    /// photographs the hiker deleted. See the app's `HikeCommonsPhotos`.
    public var commonsPhotosAsked: Bool = false

    /// Every link this hike was shared by, oldest first — see
    /// ``HikeShareLink`` for why each is written before its record is saved,
    /// and why the column is mirrored.
    ///
    /// Empty until the hike is shared by a link, and emptied by *Stop
    /// Sharing Link* once every record it names is gone.
    public var shareLinks: [HikeShareLink] = []

    // swiftlint:disable discouraged_optional_collection
    /// Every finished walk along this trail — see ``HikeWalk`` for why a walk
    /// is a row of its own rather than a value here like ``photos``.
    ///
    /// Optional because CloudKit mirroring requires every relationship to
    /// be, and read through ``HikeWalk``'s own `hikeID` column rather than
    /// through here: the History segment's query filters on that column so a
    /// write to this row does not re-rank it. What this is for is the
    /// cascade, which takes the walks with the hike.
    @Relationship(deleteRule: .cascade, inverse: \HikeWalk.hike) public var walks: [HikeWalk]?

    /// Every place marked along this trail — see ``TrailPoint``, and
    /// ``orderedPlaces`` for the order they are read in.
    ///
    /// Optional for the reason above, and read through *here* rather than
    /// through a query on ``TrailPoint/hikeID``, which is where this differs
    /// from ``walks``: no screen lists places across hikes, and both callers
    /// want this trail's, ordered against this trail's line. The cascade does
    /// the same job either way.
    @Relationship(deleteRule: .cascade, inverse: \TrailPoint.hike) public var trailPoints: [TrailPoint]?
    // swiftlint:enable discouraged_optional_collection

    /// The resolved ``HikeLocalState``, remembered so repeated tile-ownership
    /// questions cost one fetch per hike rather than one per question.
    ///
    /// `@Transient` because it is a pointer into the *other* store: persisting
    /// it would be persisting a cross-store reference, which is the thing that
    /// cannot exist. Invalidated by ``Hike/deleteLocalState()`` and by the
    /// context-attachment and deletion checks in ``Hike/resolveLocalState()``.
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
        symbol: String = "figure.hiking",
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
        self.symbol = symbol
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
    /// Registers this route as an observation dependency without decoding
    /// its externally stored value.
    ///
    /// It says the hike was saved, not that its line changed: with a `@Query`
    /// live in a window, every save to the store refreshes every registered
    /// hike and notifies `route` on each — see ``lineRevision``, which is what
    /// says a line is new. Its one reader, a hike's screen (`ShownLine`),
    /// registers it for that alone: to ask again whose read it takes its line
    /// from when the selection may have moved.
    func trackRouteChanges() {
        access(keyPath: \.route)
    }

    /// How many times this instance's line has been replaced through
    /// ``replaceRoute(with:)``.
    ///
    /// This, rather than ``route``, is what a reader of the line watches
    /// (#1228). With a `@Query` live in a window, every save to the store —
    /// any context's, of any hike — refreshes every registered hike and
    /// notifies every observer of every persisted property, `route`
    /// included, whether or not anything about it changed. That was measured
    /// on iOS 18.6 and 27 for a save of another hike's tint, a rename in
    /// another context, and a Core Data context on SwiftData's own
    /// coordinator standing in for the mirroring import. A registration on
    /// `route` therefore cannot tell a new line from a rename two rows down.
    /// This counter is `@Transient`, so no store and no refresh reaches it: it
    /// moves only when this context writes a line. A line another context
    /// saved is the app's to notice, from the store's history
    /// (`StoreHistoryCheck`): `SelectedLineStoreWatch` notices it for the
    /// selected hike, and for a hike whose screen the selection has left,
    /// and the *Hilliest* list for the hikes it lists.
    var lineRevision: Int {
        access(keyPath: \.lineRevision)
        return lineReplacements
    }

    /// Registers ``lineRevision`` as an observation dependency, which is all
    /// a reader that re-reads the line on its own terms needs.
    func trackLineReplacements() {
        access(keyPath: \.lineRevision)
    }

    /// Replaces the route, and the duration stored from it, and moves
    /// ``lineRevision``.
    ///
    /// The one way to write ``route`` once the hike exists, and here, in the
    /// file that declares it, because its setter is private: a recording's
    /// save, *Edit Route*, heights filled onto a line, and every rollback that
    /// puts a line back all come through here, so none of them can leave
    /// ``durationSeconds`` describing the line before, or a reader of
    /// ``lineRevision`` drawing it. The revision moves last, so whoever it
    /// notifies finds the new line already in place.
    func replaceRoute(with route: [RouteCoordinate]) {
        self.route = route
        durationSeconds = HikeRouteStatistics.duration(of: route)
        withMutation(keyPath: \.lineRevision) { lineReplacements &+= 1 }
    }
}

// MARK: - Device-local state

extension Hike {
    /// This hike's device-local record, or `nil` if this device has never
    /// stored tile claims, a walk in progress, or recording ownership for it.
    ///
    /// Resolved once and remembered, because ``StoredTileDeletionPlan`` asks
    /// every hike in the library for its claim and a fetch each would put the
    /// whole library's worth on the main actor during a delete — the same cost
    /// ``hasStoredTiles`` was written to avoid in the first place.
    public var localState: HikeLocalState? { try? resolveLocalState() }

    /// The same record, with a sidecar fetch that failed propagated rather
    /// than read as "this device has stored nothing for this hike".
    ///
    /// The passthroughs below cannot make that distinction and should not try
    /// to — they answer twenty call sites that only ever wanted a list of tile
    /// keys. ``tileClaim()`` and recording ownership need the distinction
    /// because their answers authorize deletion.
    ///
    /// Resolving through here also warms the cache the passthroughs read, so a
    /// claim set taken this way cannot be contradicted a line later by a
    /// second fetch that happens to fail.
    public func resolveLocalState() throws -> HikeLocalState? {
        guard let modelContext else {
            cachedLocalState = nil
            return nil
        }
        if let cachedLocalState, !cachedLocalState.isDeleted,
           cachedLocalState.modelContext === modelContext {
            return cachedLocalState
        }
        // Rolling back an insertion detaches its model without leaving it
        // marked deleted. Reusing that row would make a later write succeed
        // only in memory, outside the context whose save reports success.
        cachedLocalState = nil
        let found = try HikeLocalState.fetchExisting(for: id, in: modelContext)
        cachedLocalState = found
        return found
    }

    /// The same record, brought into existence by the first write.
    ///
    /// `nil` for a hike with no context — a value built but never inserted, or
    /// one already deleted — which makes the passthrough setters below no-ops
    /// there rather than silently inserting a sidecar into nothing.
    ///
    /// `nil` too when the sidecar fetch fails, which drops the write. A failed
    /// fetch is not a missing row, and creating one on it would fork this
    /// hike's sidecar into two rows, of which a later read finds only one.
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

    /// Records of offline tile downloads for this hike, enough to recompute
    /// (and so measure and remove) exactly the tiles each one saved.
    ///
    /// Reads through to ``HikeLocalState``, which lives in the unmirrored
    /// store — see that type for why this cannot be a column on `Hike` any
    /// more. Kept as a property rather than made an explicit lookup so the
    /// twenty call sites that only ever wanted a list of tile keys did not all
    /// have to learn about a second store.
    public var offlineDownloads: [OfflineDownloadRecord] {
        get { localState?.offlineDownloads ?? [] }
        set { mutableLocalState?.offlineDownloads = newValue }
    }

    /// Cache keys of tiles auto-saved for this hike while browsing.
    public var autoSavedTileKeys: [String] {
        get { localState?.autoSavedTileKeys ?? [] }
        set { mutableLocalState?.autoSavedTileKeys = newValue }
    }

    /// The walk under way along this trail on this device, if any — see
    /// ``TrailWalkRecord`` for why it is device-local and lives here rather
    /// than in a row that syncs.
    public var walkInProgress: TrailWalkRecord? {
        get { localState?.walkInProgress }
        set { mutableLocalState?.walkInProgress = newValue }
    }

    /// Whether this device has positively claimed the recording through its
    /// local journal. A sidecar's mere existence proves nothing about that.
    public var ownsRecordingDraft: Bool {
        get { localState?.ownsRecordingDraft ?? false }
        set { mutableLocalState?.ownsRecordingDraft = newValue }
    }

    /// The watch recording this hike was imported from, if it was — see
    /// ``HikeLocalState/watchSessionID`` for why the fact is device-local.
    public var watchSessionID: UUID? {
        get { localState?.watchSessionID }
        set { mutableLocalState?.watchSessionID = newValue }
    }

    /// This hike's place in a hand-ordered list — see
    /// ``HikeLocalState/listOrder`` for why the order does not sync, and
    /// ``HikeListOrder`` for what `nil` means.
    public var listOrder: Int? {
        get { localState?.listOrder }
        set { mutableLocalState?.listOrder = newValue }
    }

    /// The cached climb and descent — see ``HikeLocalState/climbMeters`` for
    /// why they are cached and why the cache is device-local.
    public var climbMeters: Double? {
        get { localState?.climbMeters }
        set { mutableLocalState?.climbMeters = newValue }
    }

    public var descentMeters: Double? {
        get { localState?.descentMeters }
        set { mutableLocalState?.descentMeters = newValue }
    }

    /// The route identity of the cached relief — see
    /// ``HikeLocalState/elevationRouteRevision``.
    public var elevationRouteRevision: String? {
        get { localState?.elevationRouteRevision }
        set { mutableLocalState?.elevationRouteRevision = newValue }
    }

    /// The submission this device still owes a review-queue entry for — see
    /// ``HikeLocalState/unqueuedSubmissionID`` for what it is and why it is
    /// device-local, and ``pendingCommunityQueueing`` for when it still
    /// counts.
    public var unqueuedSubmissionID: String? {
        get { localState?.unqueuedSubmissionID }
        set { mutableLocalState?.unqueuedSubmissionID = newValue }
    }

    /// The photo submission this device still owes a review-queue entry for —
    /// the contribution half of ``unqueuedSubmissionID``.
    public var unqueuedPhotoSubmissionID: String? {
        get { localState?.unqueuedPhotoSubmissionID }
        set { mutableLocalState?.unqueuedPhotoSubmissionID = newValue }
    }

    /// Removes the sidecar, for a hike on its way out of the store.
    ///
    /// Explicit because the two rows are in different stores and so cannot be
    /// related: nothing cascades, and a sidecar left behind would go on
    /// claiming this hike's tiles forever, which is precisely the leak
    /// ``TileCache/trimCache(claimedBy:)`` cannot see.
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
    /// Both halves are needed, because SwiftData answers differently at the
    /// two stages of a delete: `isDeleted` is true between `delete(_:)` and
    /// the save, and then goes *back* to false once the save detaches the
    /// object — at which point `modelContext` is what is nil. A check that
    /// asked only the first question would let a write through to a detached
    /// model, which is the quiet failure: it succeeds, and nothing persists
    /// it. `HikeAttachmentTests` pins the behaviour this reads.
    var isAttached: Bool { !isDeleted && modelContext != nil }

    /// Whether this hike was in a store and has left it: deleted, with the
    /// save still to come, or detached by the save that deleted it.
    ///
    /// Not ``isAttached`` turned round. A hike never saved has no context
    /// either, and holds every value it has in memory, so a read of it there
    /// is the only read there is. A detached hike's identifier keeps the
    /// store it came from, and a never-saved one's names none, which is how
    /// the two are told apart. A reader that reads a hike holding edits the
    /// store has not had where it is asks this first, because off a detached
    /// row a line traps (see ``resolveDecodedColumns()``), and a hike that
    /// has left its store has no line to read.
    var hasLeftItsStore: Bool {
        isDeleted || (modelContext == nil && persistentModelID.storeIdentifier != nil)
    }

    /// Reads the columns SwiftData decodes on first read, other than the
    /// lines, so that a hike about to be deleted still answers them once the
    /// save has detached it: its photographs and its two trail breakdowns.
    ///
    /// A detached hike answers its plain columns, but a decoded one read off
    /// it traps ("detached from a context without resolving attribute
    /// faults") unless it was read since the hike's last save. A save of the
    /// hike's own changes forgets what was read, so this is asked for after
    /// any such save and just before the delete. It matters because a
    /// hike's screen is drawn once more as the pop takes it away, after the
    /// deletion has been saved: deleting a hike from its own screen, with a
    /// change not yet saved, crashed in the Share payload's read of
    /// ``photos`` (1.7.1).
    ///
    /// The lines are left out. Decoding one on the main actor is the cost the
    /// app's screens avoid by reading the line off it, and a reader of a
    /// deleted hike's line asks ``isAttached`` first, as ``orderedPlaces``
    /// does, or ``hasLeftItsStore``, where it would read a hike with unsaved
    /// edits in place. `HikeDecodedColumnTests` holds this list to
    /// the schema, so a new decoded column has to be added here or be a line.
    func resolveDecodedColumns() {
        _ = photos
        _ = surfaceMetersByCategory
        _ = difficultyMetersByGrade
        _ = shareLinks
    }

    /// The persisted flag covers normal recording and recovery. The recorder's
    /// current ID bridges the short window after the finished route is saved
    /// but before shared-state and journal cleanup release ownership.
    func belongsToActiveRecording(currentHikeID: UUID?) -> Bool {
        isRecording || id == currentHikeID
    }

    /// A draft whose `isRecording` flag no device on this phone stands behind.
    ///
    /// `isRecording` is a *mirrored* column and ``ownsRecordingDraft`` is not:
    /// the claim lives in ``HikeLocalState``, which is deliberately kept in an
    /// unmirrored store. So a draft can arrive from CloudKit — onto a
    /// reinstalled app, or a second device — with the flag set and no local
    /// journal behind it, and that pairing is exactly what this asks about.
    ///
    /// `HikeRecorder.deleteOrphanedRecordingHikes()` sweeps the *owned* case
    /// and refuses this one, correctly: absent a local claim it cannot tell a
    /// dead draft from one another phone is recording into right now, and
    /// deleting a live walk is the worse mistake. That refusal is why the
    /// hikes list has to offer the choice by hand instead — see
    /// ``canBeDeletedFromLibrary(currentHikeID:)``.
    func isAbandonedRecordingDraft(currentHikeID: UUID?) -> Bool {
        isRecording && id != currentHikeID && !ownsRecordingDraft
    }

    /// Whether the hikes list may offer to delete this row.
    ///
    /// Not the inverse of ``belongsToActiveRecording(currentHikeID:)``, and
    /// the difference is a bug this fixes: gating the swipe on that predicate
    /// meant *any* row carrying `isRecording` had no Delete button built for
    /// it at all, so an abandoned draft could be neither recorded into, swept,
    /// nor removed. The live recording is the thing to protect, and this
    /// device's own journal is what identifies it.
    ///
    /// Reads ``ownsRecordingDraft`` — a fetch against the sidecar store — only
    /// once `isRecording` is already true, which is at most a row or two in a
    /// whole library.
    func canBeDeletedFromLibrary(currentHikeID: UUID?) -> Bool {
        guard belongsToActiveRecording(currentHikeID: currentHikeID) else {
            return true
        }
        return isAbandonedRecordingDraft(currentHikeID: currentHikeID)
    }
}

public extension Hike {
    /// Adds complete or partial bulk coverage without accumulating redundant
    /// records for repeated attempts at the same provider/depth.
    ///
    /// A complete record supersedes every other at its provider and depth —
    /// including a complete one planned over an older line, whose tiles the
    /// hike no longer needs once it has the map for the line it has now. A
    /// partial one is redundant only against a complete record planned over
    /// the same ``OfflineDownloadRecord/footprint``: after the trail is
    /// redrawn, the first batches of the new line's map lie outside the old
    /// grid, and dropping them would leave tiles on disk that nothing claims.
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
        guard !mergedKeys.isEmpty else { return }
        offlineDownloads.append(
            OfflineDownloadRecord(
                providerID: record.providerID,
                maxZoom: record.maxZoom,
                savedTileKeys: mergedKeys.sorted(),
                // The latest run's box. Keys are exact whatever box they were
                // planned from, so this only decides which complete record
                // later makes the union redundant — and that is the latest
                // run's.
                footprint: record.footprint
            )
        )
    }
}
