//
//  HikeActionRow.swift
//  OpenHikes
//
//  The row of equal buttons under a hike's title: Zoom, Follow, Offline and
//  Share. A view of its own, so the follow switch and the share payload redraw
//  this row alone.
//
//  *Share* is a menu while it has more than the file to offer: see
//  ``shareTile``.
//
//  The line is the screen's (``ShownLine``). This row must not read
//  `hike.route`: every save to the store draws it again.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

struct HikeActionRow<OfflineTile: View>: View {
    let hike: Hike
    /// The tiles that need a line wait for it to land.
    let line: ShownLine
    /// `nil` where there is no map: see ``HikePlaceRows``.
    var placeRows: HikePlaceRows?
    /// `nil` for a launch that must not reach the public database: see
    /// ``OpenHikesModel/makeHikeLinkPublisher()``.
    let hikeLinks: HikeLinkSharing?
    /// `nil` for a launch with no watch link: see
    /// ``OpenHikesModel/makeWatchLink(container:recorder:defaults:storageIsDurable:)``.
    let watch: WatchSessionCoordinator?
    /// Kept by the hike's screens, so that a turn of the phone does not close
    /// *Share Picture*: see ``WalkShareSession``.
    @Bindable var share: WalkShareSession
    let onZoom: () -> Void
    /// ``HikeOfflineCountryTile``, or nothing for a map no downloaded country
    /// is drawn on. The screen knows which map that is.
    let offlineTile: OfflineTile

    /// Only handed on here: ``HikeLinkAlerts`` reads it.
    @State private var linkRequest = HikeLinkRequest()
    /// *Stop Sharing Link* is offered while there are any.
    @Query private var links: [HikeShareLink]
    /// Fires the success haptic.
    @State private var watchSends = 0

    init(
        hike: Hike,
        line: ShownLine,
        share: WalkShareSession,
        placeRows: HikePlaceRows? = nil,
        hikeLinks: HikeLinkSharing? = nil,
        watch: WatchSessionCoordinator? = nil,
        onZoom: @escaping () -> Void,
        @ViewBuilder offlineTile: () -> OfflineTile
    ) {
        self.hike = hike
        self.line = line
        self.placeRows = placeRows
        self.hikeLinks = hikeLinks
        self.watch = watch
        self.share = share
        self.onZoom = onZoom
        self.offlineTile = offlineTile()
        _links = Query(filter: HikeShareLink.sharing(hike.id))
    }

    /// Whether asked from this screen or from one before it.
    private var linkActivity: HikeLinkSharing.Activity? { hikeLinks?.activity(of: hike.id) }
    private var isLinking: Bool { linkActivity != nil }

    /// What VoiceOver says while the tile turns.
    private var linkActivityValue: String {
        switch linkActivity {
        case .sharing: String(localized: "Creating Link…")
        case .stopping: String(localized: "Stopping Link…")
        case nil: ""
        }
    }

    private var hasRoute: Bool { line.pointCount > 1 }
    /// For what sends the line out: see ``ShownLine/lineToHandOn``.
    private var hasRouteToShare: Bool { hasRoute && line.lineToHandOn != nil }
    /// A link and the copy on the watch can be taken back whatever the line.
    private var canTakeBack: Bool {
        (hikeLinks != nil && !links.isEmpty) || sendingWatch?.sentHikeIDs.contains(hike.id) == true
    }

    /// `nil` without a paired watch that has OpenHikes, or on a store that is
    /// not durable: see ``WatchSessionCoordinator/offersSending``.
    private var sendingWatch: WatchSessionCoordinator? {
        guard let watch, watch.offersSending else { return nil }
        return watch
    }

    var body: some View {
        // One glass sample for the row: see ``GlassStack``.
        GlassStack(spacing: ActionTileMetrics.glassSpacing) {
            HStack(spacing: 12) {
                zoomTile
                followTile
                offlineTile
                shareTile
            }
        }
        // On the row: an alert attached to a `Menu` is never presented.
        .hikeLinkAlerts(linkRequest) {
            guard let hikeLinks else { return }
            Task { await linkRequest.stop(hike, through: hikeLinks) }
        }
        // On the row for the same reason: the menu closes on the tap.
        .sensoryFeedback(HapticMoment.outcomeSucceeded.feedback, trigger: watchSends)
        // On the row for the same reason. A rotation takes this row away with
        // the cover still meant to be up, so only a dismissal that cleared the
        // flag closes the session.
        .fullScreenCover(isPresented: $share.isPresented, onDismiss: share.closed) {
            WalkShareFlow(line: line, session: share)
        }
    }

    /// The hike's latest walk. An earlier one is shared from its own summary.
    /// None of a deleted hike, whose walks trap when read.
    private var latestWalk: HikeWalk? {
        guard hike.isAttached else { return nil }
        return hike.walks?.max { $0.startedAt < $1.startedAt }
    }

    private var zoomTile: some View {
        Button(action: onZoom) {
            ActionTile(title: Text("Zoom"), mark: .icon("scope"))
        }
        .buttonStyle(.plain)
        .disabled(!hasRoute)
    }

    /// Shows the live position, and lets a matched fix start a walk. VoiceOver
    /// reads the whole phrase the visible *Follow* is short for.
    private var followTile: some View {
        Toggle(isOn: Bindable(hike).autoFollowEnabled) {
            Text("Follow This Trail")
        }
        .toggleStyle(FollowTileToggleStyle())
        .accessibilityIdentifier("follow-trail-toggle")
        .disabled(!hasRoute)
    }

    /// A menu, each choice named for what it sends, or a button that shares
    /// the file where that is the only choice.
    @ViewBuilder private var shareTile: some View {
        let route = line.lineToHandOn?.route ?? []
        let placeAnchors = hike.placeAnchors(along: route, preparedBy: placeRows)
        let sending = sendingWatch
        let walk = latestWalk
        if hike.hasPhotos || hikeLinks != nil || sending != nil || walk != nil {
            Menu {
                Group {
                    gpxLink(route, placeAnchors: placeAnchors) {
                        Label("Share GPX File", systemImage: "square.and.arrow.up")
                    }
                    if hike.hasPhotos {
                        archiveLink(route, placeAnchors: placeAnchors)
                    }
                    if let walk {
                        pictureButton(of: walk)
                    }
                }
                .disabled(!hasRouteToShare)
                if let hikeLinks {
                    linkButtons(through: hikeLinks)
                }
                if let sending {
                    watchButtons(through: sending)
                }
            } label: {
                // Making a link takes a moment and the network.
                ActionTile(title: Text("Share"), mark: isLinking ? .progress : .icon("square.and.arrow.up"))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share hike")
            .accessibilityValue(linkActivityValue)
            // The value changes while the tile turns, and its circle, which
            // would say so, is hidden.
            .accessibilityAddTraits(isLinking ? .updatesFrequently : [])
            .accessibilityIdentifier("hike-share-menu")
            .disabled(!(hasRoute || canTakeBack) || isLinking)
            // Where the share sheet points as a popover, on an iPad or a Mac.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                linkRequest.anchor = frame
            }
        } else {
            gpxLink(route, placeAnchors: placeAnchors) {
                ActionTile(title: Text("Share"), mark: .icon("square.and.arrow.up"))
            }
            .buttonStyle(.plain)
            // The tile alone says only *Share*.
            .accessibilityLabel("Share hike")
            .disabled(!hasRouteToShare)
        }
    }

    /// Shares the route as a `.gpx` file.
    ///
    /// The payload is a `Sendable` snapshot, because the system calls the
    /// exporter off the main actor, where a `@Model` must not be read. The XML
    /// is written only once a destination is picked.
    private func gpxLink(
        _ route: [RouteCoordinate],
        placeAnchors: [UUID: TrailPlaceAnchor],
        @ViewBuilder label: () -> some View
    ) -> some View {
        ShareLink(
            item: HikeGPXFile(track: GPXExport.Track(hike: hike, route: route, placeAnchors: placeAnchors)),
            preview: SharePreview(
                hike.displayTitle,
                // Drawn by the share sheet, never on this screen.
                // swiftlint:disable:next accessibility_label_for_image
                icon: Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
            ),
            label: label
        )
    }

    /// The walk's figures and line over a photograph or the map: see
    /// ``WalkShareFlow``. Here too, because its own summary is three screens
    /// down.
    private func pictureButton(of walk: HikeWalk) -> some View {
        Button {
            share.start(walk)
        } label: {
            Label {
                Text("Share Picture")
                Text("Your latest hike here, with its figures over a photo.")
            } icon: {
                Image(systemName: "photo")
            }
        }
        .accessibilityIdentifier("hike-share-picture")
    }

    /// *Share Link*, and *Stop Sharing Link* once the hike has one. The
    /// document is read when the button is pressed, never in this body.
    @ViewBuilder
    private func linkButtons(through sharing: HikeLinkSharing) -> some View {
        Button {
            // The line can have been replaced since the menu was drawn.
            guard let shared = line.lineToHandOn else { return }
            let source = HikeLinkDocument.Source(
                hike: hike,
                route: shared.route,
                distanceMeters: shared.distanceMeters,
                placeAnchors: hike.placeAnchors(along: shared.route, preparedBy: placeRows)
            )
            linkRequest.share(hike, source: source, through: sharing)
        } label: {
            // Said before the tap: this is the one choice that anybody holding
            // the address can read.
            Label {
                Text("Share Link")
                Text("Anyone with the link can see this hike.")
            } icon: {
                Image(systemName: "link")
            }
        }
        .disabled(!hasRouteToShare)
        .accessibilityIdentifier("hike-share-link")
        if !links.isEmpty {
            Button(role: .destructive) {
                linkRequest.askToStop()
            } label: {
                Label("Stop Sharing Link", systemImage: "xmark.circle")
            }
            .accessibilityIdentifier("hike-stop-sharing-link")
        }
    }

    /// *Send to Apple Watch*, and *Remove from Apple Watch* once the hike is
    /// on it: see ``WatchSentHikes``. A haptic and an announcement say it
    /// went, with no alert, because the transfer lands on its own whether or
    /// not the watch is in reach.
    @ViewBuilder
    private func watchButtons(through watch: WatchSessionCoordinator) -> some View {
        Button {
            watch.sendToWatch(SharedHikeSummary(hike))
            watchSends += 1
            AccessibilityNotification.Announcement(String(localized: "Sent to Apple Watch")).post()
        } label: {
            Label {
                Text("Send to Apple Watch")
                Text("Follow it on your watch, even without your iPhone.")
            } icon: {
                Image(systemName: "applewatch")
            }
        }
        .disabled(!hasRoute)
        .accessibilityIdentifier("hike-send-to-watch")
        if watch.sentHikeIDs.contains(hike.id) {
            Button(role: .destructive) {
                watch.removeFromWatch(hike.id)
            } label: {
                Label("Remove from Apple Watch", systemImage: "applewatch.slash")
            }
            .accessibilityIdentifier("hike-remove-from-watch")
        }
    }
}

/// *Follow* as an action tile, filled while on. A `ToggleStyle`, so the
/// control keeps a switch's value and label for VoiceOver.
private struct FollowTileToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ActionTile(
                title: configuration.isOn ? Text("Following") : Text("Follow"),
                mark: .icon("location.fill.viewfinder"),
                tint: isEnabled ? .accentColor : .secondary,
                isProminent: configuration.isOn && isEnabled
            )
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}
