//
//  HikeDetailComponents.swift
//  OpenHikes
//
//  Leaf views of ``HikeDetailView``, most of them a boundary that keeps one
//  observable read out of its body.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

/// The tile of ``HikeActionRow``. Glass, because it is a control; the
/// read-only figures are not.
struct ActionTile: View {
    enum Mark {
        /// An SF Symbol, by name.
        case icon(String)
        /// A turning circle.
        case progress
    }

    let title: Text
    /// Hidden from VoiceOver, so what it shows belongs in the control's label
    /// or value.
    let mark: Mark
    var tint = Color.accentColor
    /// Fills the glass with `tint`, the look of a switch that is on.
    var isProminent = false

    var body: some View {
        VStack(spacing: ActionTileMetrics.contentSpacing) {
            switch mark {
            case .icon(let name):
                Image(systemName: name)
                    .font(.title3)
                    .accessibilityHidden(true)
            case .progress:
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }
            // In the tile's tint whatever the mark: a disabled tile is dimmed
            // already, and a second step back leaves its title unreadable.
            title.font(.caption2.weight(.medium))
        }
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
    /// Under the 12-point gap between tiles, so they read as separate at rest
    /// and merge as the row tightens.
    static let glassSpacing: CGFloat = 10
}

/// How far along the trail the hiker is, as figures and a bar. Reads the
/// tracker and the session, so a matched fix redraws this row alone.
struct TrailProgressView: View {
    /// For the bar's colour, and for whether the walk under way is its own.
    let hike: Hike
    let profile: RouteProfile
    let tracker: TrackerState
    let session: TrailWalkSession

    var body: some View {
        // The live match when there is one, otherwise where the tracker was
        // left.
        let live = tracker.liveTrackerDistance
        let distance = live ?? tracker.trackerDistance
        // On a walk the percentage is what the walk has covered, not where the
        // hiker stands.
        let walking = session.walkedHikeID == hike.id ? session : nil
        let walked = walking?.coveredFraction
        // And the distance left is the walk's own way to the end it is going
        // for, which the time left beside it times: a hiker who turned back
        // has the way back ahead of them.
        let remaining = walking?.metersLeft ?? profile.remainingDistanceMeters(atDistance: distance)
        let fraction = walked ?? profile.fractionComplete(atDistance: distance) ?? 0
        let percent = WidgetFormat.wholePercent(fraction)
        let percentage = WidgetFormat.percent(fraction)
        let caption = walked == nil ? percentage : String(localized: "\(percentage) hiked")
        // At this walk's own pace.
        let timeLeft = walking?.secondsLeft()
        let left = timeLeft.map { String(localized: "\(Self.length(remaining)) · \(HikeFormat.travelTime($0)) left") }
            ?? String(localized: "\(Self.length(remaining)) left")

        VStack(alignment: .leading, spacing: walked == nil ? 6 : 10) {
            if walked != nil {
                WalkFigures(remaining: Self.length(remaining), timeLeft: timeLeft)
            } else {
                HStack(spacing: 6) {
                    Label(
                        title(walking: false, live: live != nil),
                        systemImage: symbol(live: live != nil)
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
                .tint(hike.tintOpaque)
            if walked != nil {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title(walking: walked != nil, live: live != nil))
        // The covered length too, because a percentage of a long trail hides
        // the first few hundred metres. A UI test waits on it to know a fix
        // landed.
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

    /// A clause at a time: the older compiler of the CodeQL build gives up on
    /// one `+` chain.
    private static func spokenValue(
        percent: Int,
        covered: Double?,
        timeLeft: TimeInterval?,
        remaining: Double
    ) -> String {
        let remainingClause = String(localized: "\(length(remaining)) remaining")
        guard let covered else { return String(localized: "\(percent) percent, \(remainingClause)") }
        // "remaining" stays last: the walk suite reads the distance off the
        // last field.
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

    private func symbol(live: Bool) -> String {
        live ? "location.fill" : "point.topleft.down.to.point.bottomright.curvepath"
    }

    private static func length(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }
}

/// Time left, distance left and the clock time at the end, as Maps' navigation
/// card has them. Silent to VoiceOver: ``TrailProgressView`` speaks it all as
/// one value.
private struct WalkFigures: View {
    let remaining: String
    /// `nil` until the walk has a pace to project.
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

/// The line under a hike's name, led by a dot of the hike's colour. A view of
/// its own, so a new tint redraws only this.
struct HikeHeaderSubtitle: View {
    let hike: Hike
    let text: String
    /// About a capital's height in the text beside it, and scaled with it.
    @ScaledMetric(relativeTo: .subheadline) private var dotSize: CGFloat = 10

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(hike.tintOpaque)
                .frame(width: dotSize, height: dotSize)
                .accessibilityHidden(true)
            Text(text)
        }
    }
}

/// Holds the reads of the hike's tint and of the map's colours for the line,
/// which are measured after the screen opens, so that either redraws the graph
/// alone.
struct HikeElevationChart: View {
    let hike: Hike
    let profile: RouteProfile
    let tracker: TrackerState
    /// `nil` where there is no map.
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

/// The card under the graph: how far along the trail the hiker is, and the
/// walk under way.
///
/// Up while a fix is matched onto this trail, while it is being hiked, and
/// while another is, for the line that says which. Not for a trail nobody is
/// on, whatever *Follow* says, because Follow is on until it is turned off.
///
/// ``WalkControls`` stays in the hierarchy either way: it draws nothing
/// without a walk, and it opens the summary of one that ended by itself.
///
/// What this body reads does not move with a fix: ``TrackerState/isOnTrail``,
/// and which hike the session is walking.
struct HikeProgressCard: View {
    let hike: Hike
    let profile: RouteProfile
    let tracker: TrackerState
    let session: TrailWalkSession
    /// Clear space over the card while it is up. The screen's stack has none,
    /// so a card that is down leaves no gap.
    var topSpacing: CGFloat = 0
    let onOpenWalk: (HikeWalk) -> Void

    /// What of the card is drawn.
    nonisolated struct Parts: Equatable, Sendable {
        /// While a fix is matched onto this trail, and while it is hiked,
        /// matched just now or not.
        let progress: Bool
        /// Also up for the line that says another trail is being hiked.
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
                TrailProgressView(hike: hike, profile: profile, tracker: tracker, session: session)
            }
            // Handed on as a reference.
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

/// Holds the read of the hike's tint, and has the heights of a hike with none
/// read from the elevation squares (``HikeElevationFill``). The graph takes
/// this card's place once they are saved, because the line has then changed.
struct HikeElevationPlaceholder: View {
    let hike: Hike
    let line: ShownLine

    @Environment(\.modelContext) private var context
    /// The request whose answer is out. Only its own end clears it, because a
    /// new line starts the next request while this one winds down.
    @State private var reading: HikeElevationFill.Request?

    var body: some View {
        let request = HikeElevationFill.Request(hike: hike, line: line)
        ElevationPlaceholderView(
            tint: hike.tintOpaque,
            message: reading == request ? "Reading elevation\u{2026}" : Self.message
        )
        .task(id: request) {
            guard request.isFillable, let source = OpenHikesModel.makeTrailElevationSource() else { return }
            reading = request
            defer { if reading == request { reading = nil } }
            await request.fill(hike, shown: line, from: source, in: context)
        }
    }

    private static let message: LocalizedStringKey = "No elevation data for this hike"
}

/// Holds the per-tile progress reads.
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
        // The tile shows a bare "45%" or "Saved", so the action is named here.
        .accessibilityLabel(
            downloader.phase == .downloading
                ? String(localized: "Cancel offline map download")
                : String(localized: "Save maps for offline use")
        )
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier("offline-download-button")
        // A download is a long wait, so both ways it settles are felt. The
        // others are the wait itself, a cancel the hiker asked for, and a
        // question an alert is asking.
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
            ActionTile(title: Text(downloader.percentSaved), mark: .progress)
        case .finished:
            ActionTile(title: Text("Saved"), mark: .icon("checkmark.circle.fill"), tint: .green)
        default:
            ActionTile(
                title: Text("Offline"),
                mark: .icon("arrow.down.circle"),
                tint: canDownload ? .accentColor : .secondary
            )
        }
    }
}

/// Holds the reads of the tile count.
struct OfflineDownloadStatus: View {
    let downloader: OfflineTileDownloader
    let idleNote: String?

    private var note: String? {
        switch downloader.phase {
        case .failed(let message): message
        case .finished: String(localized: "Saved for offline use.")
        case .downloading where downloader.total == 0: String(localized: "Preparing offline tiles…")
        case .downloading: String(localized: "Saving \(downloader.total) tiles…")
        // The alert carries the detail: this only keeps the row from reading
        // as idle behind it.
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

/// How this hike sits on the map: the way to restyle its line, what of the map
/// is kept for it, and the way to delete that. Holds the auto-save manifest's
/// reads, and tells the screen only when the size needs measuring.
struct HikeMapCard: View {
    /// What the selected map offers a hike for use with no signal.
    enum MapKind: Equatable {
        /// One of MapKit's own, which has no tile to keep. There are two, so
        /// it is named.
        case system(name: String)
        /// By a bulk download along the trail, or by country.
        case downloadable
        /// Kept only as it is browsed.
        case browsedOnly
    }

    let hike: Hike
    let autoSave: AutoSaveController
    let downloader: OfflineTileDownloader
    /// Read by this view alone, for the *Auto-Save Tiles* switch.
    let settings: StoredSettings
    let storedBytes: Int64?
    let map: MapKind
    let scheduleStoredBytesRefresh: () -> Void
    let deleteStoredTiles: () -> Void

    var body: some View {
        // Read once a pass: each passthrough on `Hike` fetches the row again
        // for a hike that has none, as every hike synced from another device.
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
    /// The saving notes ask the controller, not the switch, because a hike
    /// whose saved map was just deleted is not being saved for while the
    /// switch is on. The pointer to Settings is for the maps with no download
    /// alone.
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
            .accessibilityLabel("Delete this hike’s offline tiles")
            .accessibilityIdentifier("delete-offline-tiles-button")
        }
        .frame(minHeight: StatCardMetrics.rowMinimumHeight)
    }

    private static func byteText(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}
