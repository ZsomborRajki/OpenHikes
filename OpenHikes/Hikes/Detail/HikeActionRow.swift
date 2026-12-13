//
//  HikeActionRow.swift
//  OpenHikes
//
//  The row of equal buttons under a hike's title — the place-card row where
//  Apple Maps puts Directions, Call and Website: Zoom, Follow, Offline and
//  Share.
//
//  Its own view rather than a property of ``HikeDetailView``, so the follow
//  switch's state and the share payload are read here and a flip of either
//  redraws this row and nothing above it.
//
//  Starting a walk is not here. That is the navigation bar's
//  ``WalkToggleButton``, which is on screen at every detent.
//
//  *Share* is a menu: the route as a file, the route with its photographs
//  where there are any, the hike's latest walk as a picture, a link to it on
//  openhikes.app, and the trail sent to the hiker's Apple Watch to keep. On a
//  launch that can make no link, with no watch to send to and a hike with no
//  photographs and no walks, it is the one file a tap sends — see
//  ``shareTile``.
//
//  The line is the screen's, read off the main actor (``ShownLine``): this
//  row is drawn again by every save to the store, and reading `hike.route`
//  here decoded the whole line on the main actor each time (#1252).
//

import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

struct HikeActionRow<OfflineTile: View>: View {
    let hike: Hike
    /// The hike's line as its screen read it. The tiles that need a line wait
    /// for it to land, as the rest of the screen does.
    let line: ShownLine
    /// Where the places are measured along the line, kept between passes,
    /// or `nil` where there is no map — see ``HikePlaceRows``.
    var placeRows: HikePlaceRows?
    /// Where a hike's links are made and stopped, or `nil` for a launch that
    /// must not reach the public database — see
    /// ``OpenHikesModel/makeHikeLinkPublisher()``.
    let hikeLinks: HikeLinkSharing?
    /// The watch link, or `nil` for a launch with none — every hosted suite
    /// and UI run, see ``OpenHikesModel/makeWatchLink(container:recorder:defaults:storageIsDurable:)``.
    /// *Send to Apple Watch* is offered only while it has a watch with
    /// OpenHikes on it.
    let watch: WatchSessionCoordinator?
    /// *Share Picture*: the card of the hike's latest walk, kept by the
    /// hike's screens rather than here so a turn of the phone does not close
    /// it — see ``WalkShareSession``.
    @Bindable var share: WalkShareSession
    let onZoom: () -> Void
    /// ``OfflineDownloadButton``, or nothing for a map that cannot bulk
    /// download. Handed in because the download belongs to the screen, which
    /// owns the downloader and the tile source it captures.
    let offlineTile: OfflineTile

    /// *Share Link* and *Stop Sharing Link* as this screen shows them. This
    /// body only hands it on and writes where the tile is; the rest is read
    /// by ``HikeLinkAlerts``.
    @State private var linkRequest = HikeLinkRequest()
    /// The hike's links, which offer *Stop Sharing Link* while there are any.
    /// Rows of their own rather than a column on the hike — see
    /// ``HikeShareLink``.
    @Query private var links: [HikeShareLink]
    /// How many times *Send to Apple Watch* was pressed on this screen, which
    /// is what the success haptic is fired by.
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

    /// What the hike's links are doing, asked from this screen or one before
    /// it, which turns the *Share* tile.
    private var linkActivity: HikeLinkSharing.Activity? { hikeLinks?.activity(of: hike.id) }
    private var isLinking: Bool { linkActivity != nil }

    /// What VoiceOver says the tile is doing while it turns.
    private var linkActivityValue: String {
        switch linkActivity {
        case .sharing: String(localized: "Creating Link…")
        case .stopping: String(localized: "Stopping Link…")
        case nil: ""
        }
    }

    private var hasRoute: Bool { line.pointCount > 1 }

    /// The watch link while a paired watch has OpenHikes on it, which is
    /// never on an iPad or a Mac, and the store is durable — see
    /// ``WatchSessionCoordinator/offersSending``.
    private var sendingWatch: WatchSessionCoordinator? {
        guard let watch, watch.offersSending else { return nil }
        return watch
    }

    var body: some View {
        // One glass sample for the row rather than one per tile, and the
        // tiles blend into each other as the row tightens at large text
        // sizes — see ``GlassStack``.
        GlassStack(spacing: ActionTileMetrics.glassSpacing) {
            HStack(spacing: 12) {
                zoomTile
                followTile
                offlineTile
                shareTile
            }
        }
        // On the row rather than on the *Share* menu: an alert attached to a
        // `Menu` is never presented.
        .hikeLinkAlerts(linkRequest) {
            guard let hikeLinks else { return }
            Task { await linkRequest.stop(hike, through: hikeLinks) }
        }
        // On the row for the same reason, and the whole of what a send says
        // beside its announcement: the menu closes on the tap, and the next
        // time it opens it offers to take the trail off again.
        .sensoryFeedback(HapticMoment.outcomeSucceeded.feedback, trigger: watchSends)
        // On the row for the same reason, and from the sheet's contents,
        // never beside it — see *Present modals from inside the sheet's
        // contents* in `AGENTS.md`. A rotation takes this row away with the
        // cover still meant to be up, so only a dismissal that cleared the
        // flag closes the session.
        .fullScreenCover(isPresented: $share.isPresented, onDismiss: share.closed) {
            WalkShareFlow(line: line, session: share)
        }
    }

    /// The walk *Share Picture* is about: the hike's latest, since the
    /// picture a hiker wants on the way home is of the walk just made. An
    /// earlier one is shared from its own summary, under *History*.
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

    /// Shows the live position on the chart and the map, and lets a matched
    /// fix start a walk. Drawn filled while it is on, like the switch it is —
    /// and it *is* a switch to VoiceOver, where its name stays the whole
    /// phrase the visible *Follow* is short for.
    private var followTile: some View {
        Toggle(isOn: followBinding) {
            Text("Follow This Trail")
        }
        .toggleStyle(FollowTileToggleStyle())
        .accessibilityIdentifier("follow-trail-toggle")
        .disabled(!hasRoute)
    }

    /// *Share*: the route as a `.gpx` file, the route with its photographs
    /// for a hike that has some, and a link to the hike on openhikes.app.
    ///
    /// A menu, each choice named for what it sends: the two files go to
    /// different destinations, and a button that picked for the hiker would
    /// take one of them away — see `HikeActionRow+Archive.swift`, where the
    /// second was a row at the foot of the card, a screen away from the
    /// button it is the other form of. The link is for a person rather than
    /// an app: somebody without OpenHikes, or at a computer
    /// (``HikeLinkRequest``).
    ///
    /// *Send to Apple Watch* is here too, while a paired watch has OpenHikes
    /// on it: the trail goes to the hiker's own wrist rather than to a
    /// person, which is still the hike leaving this screen for somewhere
    /// else, and the place a hiker looks for that.
    ///
    /// A launch that can make no link, with no watch to send to, shares a
    /// hike with no photographs at a tap, as it always did, because the menu
    /// would hold one choice.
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
                    // Turning while a link is made, which takes a moment and
                    // the network.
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
            // Where the share sheet points, as a popover on an iPad or a Mac.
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

    /// Hands the route to the share sheet as a `.gpx` file — the export half
    /// of the import this app already does.
    ///
    /// The payload is a `Sendable` ``GPXExport/Track`` snapshot rather than the
    /// `Hike`: `ShareLink` passes the exporter to the system, which calls it
    /// off the main actor, where a `@Model` must not be read. Building the
    /// snapshot is a retain of the route's storage, not a copy of it, and the
    /// XML itself is written only once a destination is picked.
    ///
    /// The preview carries an icon so the sheet's header reads as the document
    /// being sent rather than as a bare line of text.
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
        // Named here for both of its forms: the tile says only *Share*.
        .accessibilityLabel("Share hike")
    }

    /// *Share Picture*: the walk's figures and line over a photograph or the
    /// map, arranged before it is sent — see ``WalkShareFlow``.
    ///
    /// Here as well as on the walk's own summary, which is three screens
    /// down from the hike: a hiker looking to share what they just walked
    /// looks under *Share*.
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

    /// *Share Link*, and *Stop Sharing Link* once the hike has a link.
    ///
    /// The document is read from the line and places this screen holds when
    /// the button is pressed, never in this body.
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
            // Said before the tap, under the choice, because a link is the
            // one way of sharing here that puts the hike where anybody holding
            // its address can read it.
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
    /// on it — the pair *Share Link* and *Stop Sharing Link* are.
    ///
    /// A send keeps the trail on the watch, listed under *Sent from iPhone*
    /// whatever its age, to follow with the phone out of range — see
    /// ``WatchSentHikes``. What says it went is a success haptic and, for
    /// VoiceOver, an announcement: no alert, as *Share Link* raises none
    /// before its share sheet, and the transfer queues and lands on its own
    /// whether or not the watch is in reach.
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

    private var followBinding: Binding<Bool> {
        Binding(
            get: { hike.autoFollowEnabled },
            set: { hike.autoFollowEnabled = $0 }
        )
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

/// *Follow* as an action tile: outlined while off, filled and reading
/// *Following* while on.
///
/// A `ToggleStyle` rather than a button that flips a flag, so the control
/// keeps the switch semantics a `Toggle` carries — its on/off value and the
/// label it is announced by — whatever it looks like.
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
