//
//  WalkSummaryView.swift
//  OpenHikes
//
//  What one walk came to, laid out as the hike's own screen is: the trail's
//  profile first, with the stretches the walk covered drawn on it, then the
//  walk's own figures, the day it was walked on, the rest of its numbers and
//  the hike's photographs.
//
//  It was a percentage over a bar, with no graph of its own because the
//  trail's was one segment away. The bar said how much of the trail and not
//  which, and the figures under it were the trail's rather than the walk's —
//  see ``WalkSummaryCoverage`` for the graph, and ``WalkShareFigures`` for
//  the four figures, which are the share card's.
//
//  The stretches are on the map for as long as the summary is up, and leave
//  with it. They used to wait for *Show on Map* and then stay until another
//  hike was selected, so the map behind the summary said nothing about the
//  walk until it was asked, and went on saying it over the hike's own
//  screen. *Show on Map* is in the bar now, with *Share*, and brings the map
//  to what is already drawn.
//
//  The photographs are the hike's, in the section the hike's own screen
//  draws them in (``HikePhotoSection``), so a hike with none offers to find
//  some here too.
//

import CoreLocation
import OpenHikesData
import OpenHikesShared
import SwiftUI

/// What a summary shows the hike's photographs with — see
/// ``HikePhotoSection``, which takes the same.
struct WalkSummaryPhotos {
    /// *Find Photos of This Hike* asked from here, kept by the sheet for the
    /// summary's route — see ``SheetPresentation/walkPhotoDiscovery(for:)``.
    let discovery: PhotoDiscoverySession
    /// The hike's own question to Wikimedia Commons, which its screen under
    /// this one may have asked already.
    let commons: HikeCommonsPhotos
    let settings: StoredSettings
    /// Where the photographs are pinned on the map while the summary is up,
    /// so that the gallery's *Show on Map* has a pin to open.
    var pins: PhotoMapPinController?
    /// Opens the gallery at a photograph.
    let onOpen: (HikePhoto) -> Void
}

struct WalkSummaryView: View {
    let walk: HikeWalk
    /// The hike's line, which the screen under this one has usually read
    /// already. Nothing here reads `hike.route`: under the hikes list's
    /// query, that decoded the whole line on the main actor when the summary
    /// opened and again after every save — see ``ShownLine``.
    let line: ShownLine
    /// Where the covered stretches are drawn — see ``WalkHighlight``.
    let walkHighlight: WalkHighlight
    /// The map's pin, which a touch on the graph moves — see
    /// ``RouteHighlight``.
    let highlight: RouteHighlight
    let mapController: MapController
    /// The share card, kept by the sheet rather than here: a rotation
    /// replaces this view, and the card has to outlive it — see
    /// ``WalkShareSession``.
    @Bindable var share: WalkShareSession
    /// `nil` for a walk whose hike has gone, which has no photographs.
    let photos: WalkSummaryPhotos?
    /// Told when *Show on Map* has fitted the map, so the sheet can get out
    /// of its way.
    var onShowOnMap: () -> Void = { /* no-op default */ }

    /// The trail as this screen reads it, built off the main actor: the
    /// route is walked for it, and a summary is not the place to pay that on
    /// the frame that pushed it. It answers every question this screen has
    /// of the route — the graph and the ascent it shows, whether the trail is
    /// still the one the walk was walked along, and the geometry the covered
    /// stretches are drawn over.
    @State private var trail: WalkSummaryTrail?
    /// Bumped by *Show on Map*, so the fitting runs as a `.task` the view
    /// owns rather than as a `Task` that outlives it — see ``showOnMap()``.
    @State private var showOnMapRequest = 0
    /// The stretches this summary has on the map, as ``WalkHighlight`` names
    /// them, so that it takes off its own and no other summary's.
    @State private var shownStretches: Int?
    /// The graph's tracker, in a reference type this body never reads — see
    /// ``TrackerState``.
    @State private var tracker = TrackerState()

    private static let sectionSpacing: CGFloat = 24

    private var hike: Hike? { walk.hike }
    private var tint: Color { hike?.tintOpaque ?? .green }
    private var profile: RouteProfile? {
        guard let trail, trail.key == WalkSummaryRouteKey(walk: walk, line: line) else { return nil }
        return trail.profile
    }

    /// Whether the trail on screen is still the one this walk was walked
    /// along. The stretches are measured in metres from the start of *that*
    /// route, so a route re-imported or edited since would draw them against
    /// the wrong geometry — and the line, not its length, is what says so: a
    /// reversed route is as long as it was. `false` while the profile is
    /// still being built: there is nothing to draw along yet either way.
    private var routeMatchesWalk: Bool {
        guard let trail else { return false }
        return trail.matches(walk, on: line)
    }

    var body: some View {
        // Each asked once a pass: the first compares the line, and the
        // second names it.
        let trailProfile = profile
        let matches = routeMatchesWalk
        ScrollView {
            VStack(alignment: .leading, spacing: Self.sectionSpacing) {
                WalkSummaryCoverage(
                    walk: walk,
                    graph: WalkSummaryGraph(walk: walk, line: line, trail: trail),
                    // Known to be a change, rather than a profile that has
                    // not arrived.
                    trailHasChanged: trailProfile != nil && !matches,
                    tracker: tracker,
                    highlight: highlight
                )
                figureStrip(along: matches ? trailProfile : nil)
                header
                details(trailAscentMeters: trailProfile?.elevation.gainMeters)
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
        // What the side panel stands as tall as — see ``SidePanelFit``.
        .fitsSidePanel()
        // The photographs' pins, for as long as the strip that opens them is
        // up — see ``HikePhotoPinClaim``.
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
                showOnMapButton(canDraw: matches)
            }
            // Its own glass: the tinted button beside it is the screen's
            // call to action, and one capsule round both would say they were
            // a pair — see ``GlassToolbarSpacer``.
            GlassToolbarSpacer(placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button("Share", systemImage: "square.and.arrow.up") { share.start(walk) }
                    .accessibilityIdentifier("walk-share")
            }
        }
        // From the sheet's contents, never beside it — see *Present modals from
        // inside the sheet's contents* in `AGENTS.md`.
        // A rotation takes this view away with the cover still meant to be
        // up, so only a dismissal that cleared the flag closes the session.
        .fullScreenCover(isPresented: $share.isPresented, onDismiss: share.closed) {
            // Handed the trail this screen has prepared, when it has, so the
            // card does not walk the line again for its own drawings.
            WalkShareFlow(line: line, prepared: trail, session: share)
        }
        // Keyed on the line as well as the walk, for the reason the hike's
        // own screen keys its work on its line (``ShownLine``): *Edit Route*
        // keeps the hike and replaces its route, here or on another device
        // while this screen is up, and keyed on the walk alone the summary
        // went on drawing the stretches along the line that was replaced.
        .task(id: WalkSummaryRouteKey(walk: walk, line: line)) {
            await prepareTrail()
        }
        // A `.task` rather than an unstructured `Task`: that one outlived
        // this view, and a hiker who backed out and opened another trail
        // during the await had the old walk's stretches drawn over it by a
        // task nothing could stop. This one is cancelled when the summary
        // goes away.
        .task(id: showOnMapRequest) {
            guard showOnMapRequest > 0 else { return }
            await showOnMap()
        }
        // Off the map with the summary, on *Back* and on a turn of the phone,
        // which builds it again in the other host. Nothing brings it back
        // without building it: no screen is pushed over a summary, and its
        // share card and the gallery are covers, which leave it appeared.
        .onDisappear { takeStretchesOffTheMap() }
    }

    // MARK: Sections

    /// The walk's own figures: the four its share card prints, in the
    /// card's order, each left out where there is nothing true to print.
    ///
    /// - Parameter profile: The trail's, while it is still the one the walk
    ///   was walked along — see ``WalkShareFigures/init(walk:title:profile:)``.
    private func figureStrip(along profile: RouteProfile?) -> some View {
        let figures = WalkShareFigures(walk: walk, title: "", profile: profile)
        return StatStrip {
            if let distance = figures.value(of: .distance) {
                StatFigure(label: "Distance", value: distance)
            }
            if let ascent = figures.value(of: .ascent) {
                StatFigure(label: "Ascent", value: ascent)
            }
            if let time = figures.value(of: .time) {
                StatFigure(label: "Time", value: time)
            }
            if let speed = figures.value(of: .speed) {
                StatFigure(label: "Avg Speed", value: speed, spokenLabel: "Average Speed")
            }
        }
    }

    /// The day the walk was walked on, as the place-card title the hike's
    /// own screen gives its name, with its hours and its trail under it.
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

    /// When it began and ended, how far along the trail it got, and the
    /// trail's own length and climb to read the walk's against.
    private func details(trailAscentMeters: Double?) -> some View {
        StatList(title: String(localized: "Details")) {
            StatRow(label: "Started", value: HikeFormat.timestamp(walk.startedAt))
            StatRow(label: "Ended", value: HikeFormat.timestamp(walk.endedAt))
            StatRow(label: "Furthest Point", value: Self.length(walk.furthestDistanceMeters))
            StatRow(label: "Trail Distance", value: Self.length(walk.routeDistanceMeters))
            if let trailAscentMeters {
                StatRow(
                    label: "Trail Ascent",
                    value: HikeFormat.elevation(Measurement(value: trailAscentMeters, unit: UnitLength.meters))
                )
            }
        }
    }

    /// *Show on Map*, in the bar as the hike's own call to action is.
    ///
    /// Off where there are no stretches to show: a walk that covered
    /// nothing, and a trail that has changed since, which the line under the
    /// graph explains. It used to stay live on a re-imported route, return
    /// silently, and leave the hiker tapping a control that did nothing.
    private func showOnMapButton(canDraw: Bool) -> some View {
        Button("Show on Map", systemImage: "map") {
            showOnMapRequest += 1
        }
        .prominentGlassButtonStyle()
        .tint(tint)
        .disabled(hike == nil || walk.coverage.ranges.isEmpty || !canDraw)
        .accessibilityIdentifier("walk-show-on-map")
    }

    // MARK: The trail

    /// Builds the trail for the line on screen, stands the graph's tracker
    /// where the walk got to, and draws the walk's stretches on the map.
    private func prepareTrail() async {
        let key = WalkSummaryRouteKey(walk: walk, line: line)
        // Clear an outdated line only when one exists: writing nil over
        // nil rebuilds the summary without changing what it can show. Its
        // stretches go with it: they were drawn along the line it was.
        if let preparedKey = trail?.key, preparedKey != key {
            trail = nil
            takeStretchesOffTheMap()
        }
        guard !key.route.isEmpty else { return }
        guard let prepared = try? await WalkSummaryTrail.prepare(along: key),
              !Task.isCancelled,
              key == WalkSummaryRouteKey(walk: walk, line: line) else { return }
        trail = prepared
        placeTracker(along: prepared)
        await drawStretches()
    }

    /// Stands the tracker at the furthest point the walk reached, and the
    /// map's pin where the hike's own screen would have it: nowhere with
    /// *Follow* on, where the pin is the live location's, and under the
    /// tracker with it off — see ``FollowInteractionPolicy``.
    private func placeTracker(along trail: WalkSummaryTrail) {
        let distance = trail.trackerStart(of: walk, on: line)
        tracker.trackerDistance = distance
        guard let hike else { return }
        switch FollowInteractionPolicy.highlightUpdate(
            autoFollowEnabled: hike.autoFollowEnabled,
            isScrubbing: false,
            profile: trail.profile,
            trackerDistance: distance
        ) {
        case .unchanged: break
        case .clear: highlight.move(to: nil)
        case .move(let coordinate): highlight.move(to: coordinate)
        }
    }

    /// Draws the covered stretches over the route, for as long as the
    /// summary is up.
    ///
    /// - Returns: Whether there were stretches to draw: none before the
    ///   trail is prepared, and none along a trail that has changed.
    @discardableResult private func drawStretches() async -> Bool {
        guard let trail, let segments = try? await trail.coveredSegments(of: walk, on: line) else { return false }
        shownStretches = walkHighlight.show(segments)
        return true
    }

    /// Takes this summary's stretches off the map, and leaves another's —
    /// see ``WalkHighlight/clear(shownAt:)``.
    private func takeStretchesOffTheMap() {
        walkHighlight.clear(shownAt: shownStretches)
        shownStretches = nil
    }

    /// Fits the map to the route the stretches are drawn over, and lowers
    /// the sheet out of its way.
    private func showOnMap() async {
        // Drawn again first, for the stretches something else took off: a
        // selection that moved under the summary clears them.
        guard await drawStretches() else { return }
        mapController.fitToRoute()
        onShowOnMap()
    }
}
