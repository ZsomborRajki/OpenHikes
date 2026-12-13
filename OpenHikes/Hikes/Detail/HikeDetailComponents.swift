//
//  HikeDetailComponents.swift
//  OpenHikes
//
//  Helper views used only by HikeDetailView.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

/// The one tile the hike detail's action row is built from — Zoom, Follow,
/// Offline and Share. See ``HikeActionRow``.
///
/// Liquid Glass rather than the filled `.quaternary` rectangle each of the
/// three used to carry a copy of. These are controls, and glass is the
/// controls layer: the tiles now float over the sheet the way the `.glass`
/// buttons beside them do, and `.interactive()` gives them the same press
/// response, which a filled rectangle behind a `.plain` button never had.
///
/// The read-only ``StatList`` deliberately did *not* move with them. It is
/// content, not a control, and glass drawn behind content inside a glass sheet
/// reads as neither.
struct ActionTile<Content: View>: View {
    private let tint: Color
    private let isProminent: Bool
    private let content: Content

    /// - Parameter isProminent: Fills the glass with `tint` and draws the
    ///   content white — the look of a switch that is on, for the one tile in
    ///   the row that is a switch.
    init(tint: Color = .accentColor, isProminent: Bool = false, @ViewBuilder _ content: () -> Content) {
        self.tint = tint
        self.isProminent = isProminent
        self.content = content()
    }

    var body: some View {
        VStack(spacing: ActionTileMetrics.contentSpacing) { content }
            .frame(maxWidth: .infinity)
            .padding(.vertical, ActionTileMetrics.verticalPadding)
            .glassSurface(
                .regular.tint(isProminent ? tint : nil).interactive(),
                in: .rect(cornerRadius: ActionTileMetrics.cornerRadius)
            )
            .foregroundStyle(isProminent ? Color.white : tint)
    }
}

nonisolated enum ActionTileMetrics {
    static let cornerRadius: CGFloat = 12
    static let contentSpacing: CGFloat = 5
    static let verticalPadding: CGFloat = 8
    /// Under the 12pt gap between tiles, so a row reads as separate targets at
    /// rest and merges as it tightens.
    static let glassSpacing: CGFloat = 10
}

/// How far along the trail the tracked position is, as a percentage and a
/// bar.
///
/// Isolated for the same reason the graph's moving marks are (see
/// `ElevationChartView`): it reads `TrackerState` directly, so an auto-follow
/// tick invalidates this row alone rather than `HikeDetailView.body`. It also
/// makes a bad route match legible — "97%" while standing at the trailhead is
/// the symptom that a fix was matched to the wrong leg of an out-and-back,
/// which a marker on a graph hides far better than a number does.
struct TrailProgressView: View {
    let profile: RouteProfile
    let tint: Color
    /// Tracker/live-follow positions — see ``TrackerState``.
    let tracker: TrackerState
    /// The hike this row is drawn for, so it knows whether the walk under
    /// way is its own.
    var hikeID: UUID?
    /// The walk under way, if any — see ``TrailWalkSession``. Read here for
    /// the same reason `tracker` is: a matched fix that extends the walk
    /// redraws this row and nothing above it.
    var walk: TrailWalkSession?

    var body: some View {
        // The live match when auto-follow has one, otherwise wherever the
        // tracker was last left: a scrub, or the start of the trail.
        let live = tracker.liveTrackerDistance
        let distance = live ?? tracker.trackerDistance
        // While this hike is being walked, the percentage is coverage: what
        // the walk has actually spanned rather than where the hiker stands.
        let walking = walk.flatMap { session in session.walkedHikeID == hikeID ? session : nil }
        let walked = walking?.coveredFraction
        // The distance left is not. It is the walk's own way to the end it is
        // going for, which is what the time left beside it times: a hiker who
        // turned back has the way back ahead of them, and none of the ground
        // beyond the turn they never covered (#1304). Read here for the
        // reason the coverage is, and it moves on ground already covered,
        // where the coverage does not. The chart's manual position is
        // independent.
        let remaining = walking?.metersLeft ?? profile.remainingDistanceMeters(atDistance: distance)
        let fraction = walked ?? profile.fractionComplete(atDistance: distance) ?? 0
        let percent = WidgetFormat.wholePercent(fraction)
        let percentage = WidgetFormat.percent(fraction)
        let caption = walked == nil ? percentage : String(localized: "\(percentage) hiked")
        // How long that is, while a walk is under way — the rest of the route
        // at this walk's own pace. Read here, per matched fix, for the reason
        // the coverage is: this row and nothing above it redraws.
        let timeLeft = walking?.secondsLeft()
        let left = timeLeft.map { String(localized: "\(Self.length(remaining)) · \(HikeFormat.travelTime($0)) left") }
            ?? String(localized: "\(Self.length(remaining)) left")

        VStack(alignment: .leading, spacing: walked == nil ? 6 : 10) {
            if walked != nil {
                // A walk under way reads like Maps' navigation card: the three
                // numbers a hiker glances down for, big, and the bar under them.
                WalkFigures(remaining: Self.length(remaining), timeLeft: timeLeft)
            } else {
                HStack(spacing: 6) {
                    Label(
                        title(walking: false, live: live != nil),
                        systemImage: symbol(walking: false, live: live != nil)
                    )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(live == nil ? .secondary : Color.blue)

                    Spacer()

                    Text("\(caption) · \(left)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .tint(tint)
            if walked != nil {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title(walking: walked != nil, live: live != nil))
        // The covered length as well as the percentage: a percentage of a long
        // trail hides a hiker's first few hundred metres, and this is the
        // value a test waits on to know a fix landed.
        //
        // Through the same formatter as the remaining figure beside it. The
        // word "metres" used to be written into the sentence, so a US hiker
        // heard a distance in metres followed by one in miles.
        .accessibilityValue(
            Self.spokenValue(
                percent: percent,
                covered: walked.map { $0 * profile.totalDistanceMeters },
                timeLeft: timeLeft,
                remaining: remaining
            )
        )
        .accessibilityIdentifier("trail-progress")
    }

    /// Built a clause at a time rather than as one `+` chain inside the
    /// modifier: Xcode 26.6's type checker gives up on the chain, which fails
    /// the CodeQL build while Xcode 27 compiles it.
    private static func spokenValue(
        percent: Int,
        covered: Double?,
        timeLeft: TimeInterval?,
        remaining: Double
    ) -> String {
        let remainingClause = String(localized: "\(length(remaining)) remaining")
        guard let covered else { return String(localized: "\(percent) percent, \(remainingClause)") }
        // The time before the distance left rather than after it, so
        // "remaining" stays the last thing said — and the last field, which is
        // what the walk suite reads the distance off.
        var clauses = [
            String(localized: "\(percent) percent hiked"),
            String(localized: "\(length(covered)) covered"),
        ]
        if let timeLeft {
            clauses.append(String(localized: "about \(HikeFormat.spokenTravelTime(timeLeft)) to go"))
        }
        clauses.append(remainingClause)
        return clauses.joined(separator: ", ")
    }

    private func title(walking: Bool, live: Bool) -> String {
        if walking { return String(localized: "Hike Progress") }
        return live ? String(localized: "Live Progress") : String(localized: "Trail Progress")
    }

    private func symbol(walking: Bool, live: Bool) -> String {
        if walking { return "figure.walk" }
        return live ? "location.fill" : "point.topleft.down.to.point.bottomright.curvepath"
    }

    private static func length(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }
}

/// The walk's own figures, the way Apple Maps' navigation card draws them:
/// how long is left at this walk's pace, how far, and the clock time that
/// puts the hiker at the end.
///
/// Laid out by ``StatStrip``, which turns the three into a column at an
/// accessibility text size. Silent to VoiceOver, like everything else inside
/// ``TrailProgressView``: the row speaks all of it as one value.
private struct WalkFigures: View {
    let remaining: String
    /// `nil` until the walk has a pace to project — the first few hundred
    /// metres — when only the distance is worth a number.
    let timeLeft: TimeInterval?

    var body: some View {
        StatStrip {
            if let timeLeft {
                figure(HikeFormat.travelTime(timeLeft), caption: "left")
            }
            figure(remaining, caption: "to go")
            if let timeLeft {
                figure(
                    Date.now.addingTimeInterval(timeLeft).formatted(date: .omitted, time: .shortened),
                    caption: "arrival"
                )
            }
        }
    }

    private func figure(_ value: String, caption: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.bold().monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(StatCardMetrics.minimumScale)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The line under a hike's name, led by a dot of the hike's colour.
///
/// The colour was a tile beside the name, with the hiking figure every hike
/// had in it. The figure said nothing and the tile cost a long name a line,
/// so the name has the row to itself, as a Maps place card's does, and the
/// colour is a dot here: enough to say which row and which line on the map
/// this screen is.
///
/// A view of its own, so a new tint redraws the dot and nothing above it.
struct HikeHeaderSubtitle: View {
    let hike: Hike
    let text: String
    /// About a capital's height in the subheadline the text is set in, and
    /// scaled with it, so the dot stands on the baseline as a letter would.
    @ScaledMetric(relativeTo: .subheadline) private var dotSize: CGFloat = 10

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(hike.tintOpaque)
                .frame(width: dotSize, height: dotSize)
                // Decoration: the colour is the row's and the map line's,
                // and neither is named by it.
                .accessibilityHidden(true)
            Text(text)
        }
    }
}

/// Keeps route-tint changes inside the chart wrapper while tracker updates
/// continue to invalidate only what reads them inside `ElevationChartView`:
/// its readout, the marks it draws over its plot, and the value it speaks.
///
/// The map's colours for the line are read here too, for the same reason:
/// they are measured after the screen opens, and the answer landing redraws
/// the graph and nothing above it — see ``ElevationChartShade``.
struct HikeElevationChart: View {
    let hike: Hike
    let profile: RouteProfile
    let tracker: TrackerState
    /// What the map colours the selected hike's line by, or `nil` where
    /// there is no map.
    var shading: RouteShading?
    let onScrub: (Double) -> Void
    let onScrubbingChanged: (Bool) -> Void

    var body: some View {
        ElevationChartView(
            profile: profile,
            tint: hike.tintOpaque,
            shades: shading?.chartShades(for: hike.id) ?? [],
            tracker: tracker,
            onScrub: onScrub,
            onScrubbingChanged: onScrubbingChanged
        )
        .equatable()
    }
}

/// Keeps the progress-bar tint observation out of `HikeDetailView.body`.
struct HikeTrailProgress: View {
    let hike: Hike
    let profile: RouteProfile
    let tracker: TrackerState
    var walk: TrailWalkSession?

    var body: some View {
        TrailProgressView(
            profile: profile,
            tint: hike.tintOpaque,
            tracker: tracker,
            hikeID: hike.id,
            walk: walk
        )
    }
}

/// The card under the graph while there is something to follow: how far
/// along the trail the hiker is, and the walk under way.
///
/// **Not drawn for a trail nobody is on.** The card stood under every hike's
/// graph, and with no fix on the line and no walk it could only say where
/// the graph's tracker had been left, which the readout over the graph says
/// already. *Follow* is on for a hike until it is turned off, so the switch
/// alone says nothing about that: the card is up while a fix is matched onto
/// this trail or it is being hiked, and while another is, for the line that
/// says which.
///
/// ``WalkControls`` is in the hierarchy either way, exactly where it was: it
/// draws nothing without a walk, and it is what opens the summary of one
/// that reached the trail's end by itself.
///
/// A view of its own, so that what decides whether the card is up is read
/// here and not by the screen, and none of it moves with a fix: whether the
/// tracker has a match at all (``TrackerState/isOnTrail``), and which hike
/// the session is walking, its coarse state, as ``WalkControls`` reads it.
struct HikeProgressCard: View {
    let hike: Hike
    let profile: RouteProfile
    let tracker: TrackerState
    let session: TrailWalkSession
    /// Clear space over the card while it is up. The screen stacks it under
    /// the graph with no spacing of the stack's own, so a card that is not
    /// up leaves no gap behind.
    var topSpacing: CGFloat = 0
    let onOpenWalk: (HikeWalk) -> Void

    /// What of the card is drawn, for a hike the hiker is or is not on,
    /// while the session walks this hike, another, or none.
    nonisolated struct Parts: Equatable, Sendable {
        /// How far along this trail the hiker is: while a fix is matched
        /// onto it, and while it is hiked, matched just now or not.
        let progress: Bool
        /// The card itself, which is also up for the line that says another
        /// trail is the one being hiked.
        let card: Bool

        init(isOnTrail: Bool, hikeID: UUID, walkedHikeID: UUID?) {
            progress = isOnTrail || walkedHikeID == hikeID
            card = progress || walkedHikeID != nil
        }
    }

    var body: some View {
        let parts = Parts(isOnTrail: tracker.isOnTrail, hikeID: hike.id, walkedHikeID: session.walkedHikeID)
        let isUp = parts.card
        VStack(alignment: .leading, spacing: 12) {
            if parts.progress {
                HikeTrailProgress(hike: hike, profile: profile, tracker: tracker, walk: session)
            }
            // Reads the session the way the bar reads `tracker`: as a
            // reference this body hands on.
            WalkControls(hike: hike, session: session, onOpenWalk: onOpenWalk)
        }
        .padding(.vertical, isUp ? StatCardMetrics.listPadding : 0)
        .padding(.horizontal, isUp ? StatCardMetrics.listPadding : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isUp {
                RoundedRectangle(cornerRadius: StatCardMetrics.listCornerRadius)
                    .fill(.quaternary)
            }
        }
        .padding(.top, isUp ? topSpacing : 0)
    }
}

/// Keeps the empty chart's tint observation out of `HikeDetailView.body`.
///
/// A hike with no heights at all has them read once from the elevation
/// squares and saved onto it — see ``HikeElevationFill``. The chart then
/// takes this card's place, because the line the detail screen keys its
/// profile on has changed.
///
/// Whether the line has heights is asked of the line the screen read off the
/// main actor (``ShownLine``), and not of `hike.route`: this card is up on
/// every hike while its profile is being built, and reading the column here
/// decoded the whole line on the main actor on every open (#1252).
struct HikeElevationPlaceholder: View {
    let hike: Hike
    let line: ShownLine

    @Environment(\.modelContext) private var context
    /// The request whose answer is out. Only its own end clears it: a new
    /// line starts the next request while this one is still winding down.
    @State private var reading: HikeElevationFill.Request?

    var body: some View {
        let request = HikeElevationFill.Request(hike: hike, line: line)
        ElevationPlaceholderView(
            tint: hike.tintOpaque,
            message: reading == request ? "Reading elevation\u{2026}" : Self.message
        )
        // Keyed on the line turning out to need heights, and on the line
        // itself — see ``HikeElevationFill/Request``.
        .task(id: request) {
            guard request.asks, let source = OpenHikesModel.makeTrailElevationSource() else { return }
            reading = request
            defer { if reading == request { reading = nil } }
            await request.fill(hike, shown: line, from: source, in: context)
        }
    }

    // "in this file" for as long as every hike without heights had arrived as
    // one. A recorded walk with no barometer never had a file, and neither
    // has a drawn trail whose heights could not be read when it was saved.
    private static let message: LocalizedStringKey = "No elevation data for this hike"
}

/// Owns the high-frequency download observations so per-tile progress only
/// rebuilds this tile rather than the entire hike detail hierarchy.
struct OfflineDownloadButton: View {
    let downloader: OfflineTileDownloader
    let canDownload: Bool
    let start: () -> Void

    var body: some View {
        Button {
            if downloader.phase == .downloading {
                downloader.cancel()
            } else {
                start()
            }
        } label: {
            tile
        }
        .buttonStyle(.plain)
        .disabled(!canDownload && downloader.phase != .downloading)
        // The tile's text is a bare "45%" or "Saved", which says nothing about
        // what the button does — so the action is named here and the progress
        // is carried as the value.
        .accessibilityLabel(
            downloader.phase == .downloading
                ? String(localized: "Cancel offline map download")
                : String(localized: "Save maps for offline use")
        )
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier("offline-download-button")
        // A download is the longest wait in the app and the one a hiker walks
        // away from, so the two ways it settles are worth feeling.
        //
        // The other three are not, and each for its own reason. `downloading`
        // is the wait itself; `idle` is a cancel the hiker asked for a moment
        // ago; and `needsSpace` has not settled at all — it is the run stopping
        // to ask a question, and it raises an alert to ask it. Answering that
        // one belongs with the ambient haptics this change deliberately leaves
        // out, not with the outcomes.
        .sensoryFeedback(trigger: downloader.phase) { _, phase in
            switch phase {
            case .finished: HapticMoment.outcomeSucceeded.feedback
            case .failed: HapticMoment.outcomeFailed.feedback
            case .idle, .downloading, .needsSpace: nil
            }
        }
    }

    private var accessibilityValue: String {
        switch downloader.phase {
        case .downloading: downloader.percentSaved
        case .finished: String(localized: "Saved")
        case .failed: String(localized: "Failed")
        case .needsSpace: String(localized: "Needs space")
        case .idle: String(localized: "Not saved")
        }
    }

    @ViewBuilder private var tile: some View {
        switch downloader.phase {
        case .downloading:
            ActionTile {
                ProgressView().controlSize(.small)
                    .accessibilityHidden(true)
                Text(downloader.percentSaved)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        case .finished:
            ActionTile(tint: .green) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .accessibilityHidden(true)
                Text("Saved").font(.caption2.weight(.medium))
            }
        default:
            ActionTile(tint: canDownload ? .accentColor : .secondary) {
                Image(systemName: "arrow.down.circle")
                    .font(.title3)
                    .accessibilityHidden(true)
                Text("Offline").font(.caption2.weight(.medium))
            }
        }
    }
}

/// Keeps the per-tile `total` observation out of `HikeDetailView.body`.
struct OfflineDownloadStatus: View {
    let downloader: OfflineTileDownloader
    let idleNote: String?

    private var note: String? {
        switch downloader.phase {
        case .failed(let message): message
        case .finished: String(localized: "Saved for offline use.")
        case .downloading where downloader.total == 0: String(localized: "Preparing offline tiles…")
        case .downloading: String(localized: "Saving \(downloader.total) tiles…")
        // The confirmation carries the detail; this only has to stop the row
        // reading as idle while a dialog is up behind it.
        case .needsSpace: String(localized: "Waiting for space to be freed…")
        case .idle: idleNote
        }
    }

    var body: some View {
        if let note {
            Text(note)
                .font(.footnote)
                .foregroundStyle(downloader.isFailed ? .red : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
        }
    }
}

/// How this hike sits on the map, as one card: the way to the screen that
/// restyles its line, what of the map is kept for it with no signal, and the
/// way to delete that.
///
/// The last two stood under the card, as a centred caption and a line with a
/// small button, belonging to nothing. They are rows of it now.
///
/// Owns the auto-save manifest's observations, so each drain updates this
/// card and nothing above it. The parent is told only when a debounced byte
/// measurement should be scheduled.
struct HikeMapCard: View {
    /// What the selected map offers a hike for use with no signal.
    enum MapKind: Equatable {
        /// One of MapKit's own, which fetches no tile to keep. The name is
        /// the selected map's, not a fixed one, because there are two such
        /// maps to be on.
        case system(name: String)
        /// A download of its own: a bulk download along the trail, or
        /// countries.
        case downloadable
        /// Neither, so the tiles kept as they are browsed are all it has.
        case browsedOnly
    }

    let hike: Hike
    let autoSave: AutoSaveController
    let downloader: OfflineTileDownloader
    /// Read here, by this view alone, for whether *Auto-Save Tiles* is on:
    /// the hike screen above re-runs for none of it.
    let settings: StoredSettings
    let storedBytes: Int64?
    let map: MapKind
    let scheduleStoredBytesRefresh: () -> Void
    let deleteStoredTiles: () -> Void

    var body: some View {
        // The device-local record, read once for the pass. Each passthrough on
        // `Hike` fetches it again for a hike that has none — every hike another
        // device synced here, until this one stores something for it — so
        // asking them one at a time was five fetches a pass.
        let local = hike.localState
        let autoSavedCount = local?.autoSavedTileKeys.count ?? 0
        PlaceCardList(title: String(localized: "On the Map")) {
            RouteStyleRow(hike: hike)
            if !(local?.offlineDownloads.isEmpty ?? true) || autoSavedCount > 0 {
                storedTilesRow
            }
            OfflineDownloadStatus(
                downloader: downloader,
                idleNote: autoSaveNote(autoSavedCount: autoSavedCount)
            )
        }
        .onChange(of: autoSavedCount) { _, _ in
            scheduleStoredBytesRefresh()
        }
    }

    /// What the idle row says about this hike's map with no signal.
    ///
    /// The saving notes are read off the controller, not the switch: they are
    /// true only while this hike is the one being saved for, which a hike
    /// whose saved map was just deleted is not until it is selected again or
    /// the switch is moved.
    /// The pointer to Settings is for the maps with no download, the only
    /// ones where a hiker who never finds the switch has no map offline, and
    /// only while it is off.
    private func autoSaveNote(autoSavedCount count: Int) -> String? {
        if case let .system(name) = map {
            return String(localized: """
            \(name) uses no downloadable tiles. Choose another map in Map Modes to save \
            this hike for offline use.
            """)
        }
        if autoSave.isSaving(for: hike) {
            if autoSave.isCapReached(for: hike) {
                return String(localized: "Auto-saved \(count) tiles near the trail — storage limit reached.")
            }
            return String(localized: "Auto-saving tiles near the trail as you browse (\(count) so far).")
        }
        guard map == .browsedOnly, !settings.autoSavesTiles else { return nil }
        return String(localized: """
        This map can’t be downloaded. Turn on Auto-Save Tiles in Settings to save it around this \
        hike as you browse.
        """)
    }

    /// What is kept, how much room it takes, and the button that deletes it.
    private var storedTilesRow: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Label(String(localized: "Offline tiles"), systemImage: "internaldrive")
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let storedBytes {
                    Text(Self.byteText(storedBytes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Offline tiles")
            .accessibilityValue(storedBytes.map(Self.byteText) ?? String(localized: "Measuring"))

            Button(
                role: .destructive,
                action: deleteStoredTiles
            ) {
                Label("Delete", systemImage: "trash")
                    .labelStyle(.iconOnly)
                    .font(.caption.weight(.medium))
            }
            .glassButtonStyle()
            .controlSize(.small)
            .minimumTapTarget()
            // "Delete" alone doesn't say what goes.
            .accessibilityLabel("Delete this hike’s offline tiles")
            .accessibilityIdentifier("delete-offline-tiles-button")
        }
        .frame(minHeight: StatCardMetrics.rowMinimumHeight)
    }

    private static func byteText(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}
