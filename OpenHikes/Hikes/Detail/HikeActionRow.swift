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
    /// ``OfflineDownloadButton``, or nothing for a map that cannot bulk
    /// download. The screen owns the downloader and the tile source it
    /// captures.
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
    private var latestWalk: HikeWalk? {
        hike.walks?.max { $0.startedAt < $1.startedAt }
    }

    private var zoomTile: some View {
        Button(action: onZoom) {
            tile(icon: "scope", title: "Zoom")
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
        let route = line.current?.route ?? []
        let sending = sendingWatch
        let walk = latestWalk
        if hike.hasPhotos || hikeLinks != nil || sending != nil || walk != nil {
            Menu {
                gpxLink(route) {
                    Label("Share GPX File", systemImage: "square.and.arrow.up")
                }
                if hike.hasPhotos {
                    archiveLink(route)
                }
                if let walk {
                    pictureButton(of: walk)
                }
                if let hikeLinks {
                    linkButtons(through: hikeLinks)
                }
                if let sending {
                    watchButtons(through: sending)
                }
            } label: {
                if isLinking {
                    // Making a link takes a moment and the network.
                    ActionTile {
                        ProgressView()
                        Text("Share").font(.caption2.weight(.medium))
                    }
                } else {
                    tile(icon: "square.and.arrow.up", title: "Share")
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share hike")
            .accessibilityValue(linkActivityValue)
            .accessibilityIdentifier("hike-share-menu")
            .disabled(!hasRoute || isLinking)
            // Where the share sheet points as a popover, on an iPad or a Mac.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                linkRequest.anchor = frame
            }
        } else {
            gpxLink(route) {
                tile(icon: "square.and.arrow.up", title: "Share")
            }
            .buttonStyle(.plain)
            .disabled(!hasRoute)
        }
    }

    /// Shares the route as a `.gpx` file.
    ///
    /// The payload is a `Sendable` snapshot, because the system calls the
    /// exporter off the main actor, where a `@Model` must not be read. The XML
    /// is written only once a destination is picked.
    private func gpxLink(
        _ route: [RouteCoordinate],
        @ViewBuilder label: () -> some View
    ) -> some View {
        ShareLink(
            item: HikeGPXFile(track: GPXExport.Track(
                hike: hike,
                route: route,
                places: hike.orderedPlaces(along: route, preparedBy: placeRows).map(\.place)
            )),
            preview: SharePreview(
                hike.displayTitle,
                icon: Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
            ),
            label: label
        )
        // The tile alone says only *Share*.
        .accessibilityLabel("Share hike")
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
            let route = line.current?.route ?? []
            let source = HikeLinkDocument.Source(
                hike: hike,
                route: route,
                distanceMeters: line.current?.distanceMeters ?? hike.distanceMeters,
                places: hike.orderedPlaces(along: route, preparedBy: placeRows).map(\.place)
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
            watch.sendToWatch(SharedHikeSummary(watchRowOf: hike))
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

    private func tile(icon: String, title: LocalizedStringKey) -> some View {
        ActionTile {
            Image(systemName: icon)
                .font(.title3)
                .accessibilityHidden(true)
            Text(title).font(.caption2.weight(.medium))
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
                tint: isEnabled ? .accentColor : .secondary,
                isProminent: configuration.isOn && isEnabled
            ) {
                Image(systemName: "location.fill.viewfinder")
                    .font(.title3)
                    .accessibilityHidden(true)
                Text(configuration.isOn ? String(localized: "Following") : String(localized: "Follow"))
                    .font(.caption2.weight(.medium))
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}
