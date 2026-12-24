//
//  WalkSummaryView.swift
//  OpenHikes
//
//  What one walk came to, laid out as the hike's own screen is: the trail's
//  profile first, then the walk's figures, its day, the rest of its numbers
//  and the hike's photographs.
//
//  The covered stretches and the pin under the graph's tracker are on the map
//  for as long as the summary is up, and leave with it. A screen pushed over
//  the summary takes both off, and coming back starts the summary's tasks
//  again.
//

import CoreLocation
import OpenHikesData
import OpenHikesShared
import SwiftUI

struct WalkSummaryPhotos {
    /// Kept by the sheet for the summary's route.
    let discovery: PhotoDiscoverySession
    /// The hike's own question to Wikimedia Commons, which the screen under
    /// this one may have asked already.
    let commons: HikeCommonsPhotos
    let settings: StoredSettings
    /// So that the gallery's *Show on Map* has a pin to open.
    var pins: PhotoMapPinController?
    let onOpen: (HikePhoto) -> Void
}

struct WalkSummaryView: View {
    let walk: HikeWalk
    /// Nothing here reads `hike.route`: see ``ShownLine``.
    let line: ShownLine
    let walkHighlight: WalkHighlight
    let highlight: RouteHighlight
    let mapController: MapController
    /// Kept by the sheet: a rotation replaces this view, and the card has to
    /// outlive it.
    @Bindable var share: WalkShareSession
    /// `nil` for a walk whose hike has gone.
    let photos: WalkSummaryPhotos?
    /// Told when *Show on Map* has fitted the map, so the sheet can get out of
    /// its way.
    var onShowOnMap: () -> Void = { /* no-op default */ }

    /// The trail as this screen reads it, built off the main actor.
    @State private var trail: WalkSummaryTrail?
    /// Bumped by *Show on Map*, so the fitting runs as a `.task` the view owns
    /// rather than as a `Task` that outlives it.
    @State private var showOnMapRequest = 0
    /// The stretches this summary has on the map, so that it takes off its own
    /// and no other summary's.
    @State private var shownStretches: Int?
    /// In a reference type this body never reads: see ``TrackerState``.
    @State private var tracker = TrackerState()
    @State private var pin = WalkSummaryPin()

    private static let sectionSpacing: CGFloat = 24

    private var hike: Hike? { walk.hike }
    private var tint: Color { hike?.tintOpaque ?? .green }

    var body: some View {
        // Each asked once a pass.
        let stretches = WalkSummaryStretchKey(walk: walk, line: line, trail: trail)
        // `false` while the trail is still being prepared.
        let matches = stretches.isAlongTrail
        // The only profile a section here is given its figures from.
        let walkedProfile = trail?.walkedProfile(of: walk, on: line)
        ScrollView {
            VStack(alignment: .leading, spacing: Self.sectionSpacing) {
                WalkSummaryCoverage(
                    walk: walk,
                    graph: ElevationGraph(walk: walk, line: line, trail: trail),
                    // Known to be a change, rather than a profile that has not
                    // arrived.
                    trailHasChanged: stretches.trailRevision != nil && !matches,
                    tracker: tracker,
                    pin: pin,
                    highlight: highlight
                )
                figureStrip(along: walkedProfile)
                header
                details(trailAscentMeters: walkedProfile?.elevation.gainMeters)
                if let hike, let photos {
                    HikePhotoSection(
                        hike: hike,
                        line: line,
                        discovery: photos.discovery,
                        commons: photos.commons,
                        settings: photos.settings,
                        onOpen: photos.onOpen
                    )
                }
            }
            .padding()
        }
        .softScrollEdgeEffect(for: .top)
        .fitsSidePanel()
        .background {
            if let hike, let photos {
                HikePhotoPinClaim(hike: hike, controller: photos.pins, onOpen: photos.onOpen)
            }
        }
        .navigationTitle("Hike Summary")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                showOnMapButton(canDraw: matches && !stretches.ranges.isEmpty)
            }
            // Its own glass: one capsule round both would say they were a pair.
            GlassToolbarSpacer(placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button("Share", systemImage: "square.and.arrow.up") { share.start(walk) }
                    .accessibilityIdentifier("walk-share")
            }
        }
        // A rotation takes this view away with the cover still meant to be up,
        // so only a dismissal that cleared the flag closes the session.
        .fullScreenCover(isPresented: $share.isPresented, onDismiss: share.closed) {
            WalkShareFlow(line: line, prepared: trail, session: share)
        }
        // Keyed on the line as well as the walk: *Edit Route* keeps the hike
        // and replaces its route, here or on another device.
        .task(id: WalkSummaryRouteKey(walk: walk, line: line)) {
            await prepareTrail()
        }
        .task(id: stretches) {
            await showStretches()
        }
        // A `.task`, because it is canceled with the summary: an unstructured
        // one could draw this walk's stretches over the next trail opened.
        .task(id: showOnMapRequest) {
            guard showOnMapRequest > 0 else { return }
            await showOnMap()
        }
        // On *Back*, on a rotation, which builds the summary again in the other
        // host, and under a screen pushed over it. A cover leaves it appeared.
        .onDisappear {
            takeStretchesOffTheMap()
            pin.release(highlight)
        }
    }

    // MARK: Sections

    /// The four figures the walk's share card prints, each left out where there
    /// is nothing true to print.
    private func figureStrip(along profile: RouteProfile?) -> some View {
        let figures = WalkShareFigures(walk: walk, title: "", profile: profile)
        return StatStrip {
            if let distance = figures.value(of: .distance) {
                StatFigure(label: "Distance", value: distance, spokenValue: figures.spokenValue(of: .distance))
            }
            if let ascent = figures.value(of: .ascent) {
                StatFigure(label: "Ascent", value: ascent, spokenValue: figures.spokenValue(of: .ascent))
            }
            if let time = figures.value(of: .time) {
                StatFigure(label: "Time", value: time, spokenValue: figures.spokenValue(of: .time))
            }
            if let speed = figures.value(of: .speed) {
                StatFigure(
                    label: "Avg Speed",
                    value: speed,
                    spokenLabel: "Average Speed",
                    spokenValue: figures.spokenValue(of: .speed)
                )
            }
        }
    }

    private var header: some View {
        PlaceCardHeader {
            Text(walk.startedAt.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(.isHeader)
        } subtitle: {
            let hours = Self.hours(from: walk.startedAt, to: walk.endedAt)
            if let hike {
                HikeHeaderSubtitle(hike: hike, text: [hours, hike.displayTitle].joined(separator: " · "))
            } else {
                Text(hours)
            }
        }
    }

    /// - Parameter trailAscentMeters: `nil` once the trail has changed, which
    ///   takes the row away.
    private func details(trailAscentMeters: Double?) -> some View {
        StatList(title: String(localized: "Details")) {
            StatRow(label: "Started", value: HikeFormat.timestamp(walk.startedAt))
            StatRow(label: "Ended", value: HikeFormat.timestamp(walk.endedAt))
            StatRow(
                label: "Furthest Point",
                value: HikeFormat.length(walk.furthestDistanceMeters),
                spokenValue: HikeFormat.spokenLength(walk.furthestDistanceMeters)
            )
            StatRow(
                label: "Trail Distance",
                value: HikeFormat.length(walk.routeDistanceMeters),
                spokenValue: HikeFormat.spokenLength(walk.routeDistanceMeters)
            )
            if let trailAscentMeters {
                StatRow(
                    label: "Trail Ascent",
                    value: HikeFormat.elevation(trailAscentMeters),
                    spokenValue: HikeFormat.spokenElevation(trailAscentMeters)
                )
            }
        }
    }

    /// Off where there are no stretches to show, rather than a control that
    /// does nothing.
    private func showOnMapButton(canDraw: Bool) -> some View {
        Button("Show on Map", systemImage: "map") {
            showOnMapRequest += 1
        }
        .prominentGlassButtonStyle()
        .tint(tint)
        .disabled(hike == nil || !canDraw)
        .accessibilityIdentifier("walk-show-on-map")
    }

    // MARK: The trail

    /// Builds the trail for the line on screen, and stands the graph's tracker
    /// where the walk got to.
    private func prepareTrail() async {
        let key = WalkSummaryRouteKey(walk: walk, line: line)
        if let trail, trail.key == key {
            // Back from a screen pushed over this one: the tracker stays where
            // the hiker left it, and only the pin has to be put back.
            placePin(along: trail)
            return
        }
        // Writing nil over nil rebuilds the summary for nothing.
        if trail != nil { trail = nil }
        guard !key.route.isEmpty else { return }
        guard let prepared = try? await WalkSummaryTrail.prepare(along: key),
              !Task.isCancelled,
              key == WalkSummaryRouteKey(walk: walk, line: line) else { return }
        trail = prepared
        tracker.trackerDistance = prepared.trackerStart(of: walk, on: line)
        placePin(along: prepared)
    }

    /// Stands the map's pin where the hike's own screen would have it: see
    /// ``FollowInteractionPolicy``.
    private func placePin(along trail: WalkSummaryTrail) {
        guard let hike else { return }
        switch FollowInteractionPolicy.highlightUpdate(
            autoFollowEnabled: hike.autoFollowEnabled,
            isScrubbing: false,
            profile: trail.profile,
            trackerDistance: tracker.trackerDistance
        ) {
        case .unchanged: break
        case .clear: pin.move(highlight, to: nil)
        case .move(let coordinate): pin.move(highlight, to: coordinate)
        }
    }

    /// Draws the walk's stretches, or takes off the ones this summary had drawn
    /// where there are none to draw any more.
    private func showStretches() async {
        // A canceled drawing decides nothing: the summary has gone, or a newer
        // key is about to draw.
        guard await !drawStretches(), !Task.isCancelled else { return }
        takeStretchesOffTheMap()
    }

    /// - Returns: whether there were stretches to draw.
    private func drawStretches() async -> Bool {
        guard let trail, let segments = try? await trail.coveredSegments(of: walk, on: line) else { return false }
        shownStretches = walkHighlight.show(segments)
        return true
    }

    private func takeStretchesOffTheMap() {
        walkHighlight.clear(shownAt: shownStretches)
        shownStretches = nil
    }

    private func showOnMap() async {
        // Drawn again first: a selection that moved under the summary clears
        // them.
        guard await drawStretches() else { return }
        mapController.fitToRoute()
        onShowOnMap()
    }
}
