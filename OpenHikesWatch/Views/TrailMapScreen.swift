//
//  TrailMapScreen.swift
//  OpenHikesWatch
//
//  A trail opens as a map, because "which way now" is what is asked at a fork;
//  the figures are a button away.
//
//  The watch fetches MapKit's tiles for itself, so no map crosses the link. Out
//  of range the line still draws, on an empty map.
//
//  A fix redraws only what reads it: ``TrailMapFull`` holds the camera, and
//  this screen reads only the trail. The route is drawn by a function taking
//  plain values, because a `@MapContentBuilder` property on a view reads that
//  view's `@Environment`, which SwiftUI never injects when another view's body
//  calls it.
//

import Foundation
import MapKit
import OpenHikesShared
import SwiftUI

/// The trail's line, and the system's own dot for the hiker. Not the matched
/// position, which vanishes as the hiker steps off the trail, just when they
/// look to see where they are.
///
/// Drawn run by run: `walkedRuns` and `pausedStretches` are indices into
/// `coordinates`, cut at the legs ``WatchRouteTracker`` refuses.
@MapContentBuilder
func trailMapContent(
    coordinates: [CLLocationCoordinate2D],
    walkedRuns: [Range<Int>],
    pausedStretches: [Range<Int>],
    tint: Color
) -> some MapContent {
    // A pause: ground nobody walked. In the phone's paused style, with no
    // casing and under everything else, so it never reads as a line to follow.
    ForEach(pausedStretches, id: \.self) { stretch in
        MapPolyline(coordinates: Array(coordinates[stretch]))
            .stroke(
                tint.opacity(pausedOpacity),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: pausedDash)
            )
    }
    // A dark casing, or a line in the hike's tint is lost over a lake or a
    // road. Every run's casing goes before any run's line, so that where two
    // runs cross no casing cuts through a line.
    ForEach(walkedRuns, id: \.self) { run in
        MapPolyline(coordinates: Array(coordinates[run]))
            .stroke(
                .black.opacity(casingOpacity),
                style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
            )
    }
    ForEach(walkedRuns, id: \.self) { run in
        MapPolyline(coordinates: Array(coordinates[run]))
            .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
    }
    // Which end is which. The titles are hidden, not left off: a marker needs a
    // name for the accessibility tree. Typed as keys, because a bare literal
    // inside this builder is not extracted into the String Catalog.
    if let start = coordinates.first {
        Annotation("Start" as LocalizedStringKey, coordinate: start) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
        }
        .annotationTitles(.hidden)
    }
    if let finish = coordinates.last, coordinates.count > 1 {
        Annotation("Finish" as LocalizedStringKey, coordinate: finish) {
            Image(systemName: "flag.checkered")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .shadow(radius: 2)
        }
        .annotationTitles(.hidden)
    }
    UserAnnotation()
}

/// Enough to part the line from what it crosses, short of a black line with a
/// colored core on a dark map.
private let casingOpacity = 0.45

/// The alpha and dots of the phone's paused stretch,
/// `MapCoordinator+RouteStyles.swift`.
private let pausedOpacity = 0.4
private let pausedDash: [CGFloat] = [1, 6]

extension WatchTrailPackage {
    var mapCoordinates: [CLLocationCoordinate2D] {
        points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }

    var mapTint: Color { Color(hex: tintHex) ?? .green }
}

/// One trail, opened: the map, and the way to its figures.
///
/// The figures are a sheet, not a push. A push takes this view off screen, and
/// its `onDisappear` would stop the position feed the figures are made of.
struct TrailMapScreen: View {
    let hikeID: UUID
    let name: String

    @Environment(WatchModel.self) private var model

    /// Which screen holds the follow claim, so that this one's leaving drops
    /// only its own: see ``WatchFollowClaim``. `@State`, to be the same value
    /// from appearing to leaving.
    @State private var followClaimID = UUID()

    // periphery:ignore - read through its projected value, which the index
    // does not record as a use: `$isShowingFigures` is handed to `TrailMapFull`
    // and to the `.sheet` below, and the sheet is what the button opens.
    @State private var isShowingFigures: Bool

    /// - Parameter initiallyShowingFigures: `true` only from a launch that
    ///   asked for the figures, for `Scripts/watch-screenshots.sh`, which
    ///   cannot tap.
    init(hikeID: UUID, name: String, initiallyShowingFigures: Bool = false) {
        self.hikeID = hikeID
        self.name = name
        _isShowingFigures = State(initialValue: initiallyShowingFigures)
    }

    var body: some View {
        content
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .task {
                // It can run after this screen has left, and is canceled then.
                // A claim taken then would outlive the screen, and the feed
                // with it.
                guard !Task.isCancelled else { return }
                model.selectTrail(hikeID)
                model.startFollowing(hikeID, for: followClaimID)
            }
            .onDisappear {
                // Whatever is recording: see ``WatchFollowClaim``.
                model.stopFollowing(for: followClaimID)
            }
    }

    @ViewBuilder private var content: some View {
        if let trail = model.trail, trail.hikeID == hikeID, trail.isDrawable {
            TrailMapFull(trail: trail, isShowingFigures: $isShowingFigures)
                .overlay(alignment: .bottom) { refusedCaption }
                .sheet(isPresented: $isShowingFigures) {
                    NavigationStack {
                        TrailDetailView(trail: trail)
                            // The root's banner is under this sheet. Inside the
                            // stack, so that it stands below the close button.
                            .overlay(alignment: .top) { JunctionCueBanner() }
                    }
                }
        } else {
            waiting
        }
    }

    /// Why there is no dot on the map. Over the map, not instead of it, since
    /// the route is worth seeing without one.
    @ViewBuilder private var refusedCaption: some View {
        if model.recorder.isLocationRefused {
            Text("Location is off, so your position isn’t shown.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.thinMaterial, in: .capsule)
                .padding(.bottom, 4)
        }
    }

    private var waiting: some View {
        VStack(spacing: 6) {
            ProgressView()
            Text(
                model.link.isReachable
                    ? String(localized: "Fetching this trail from your iPhone…")
                    : String(localized: "Waiting for your iPhone to come back in range…")
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 8)
    }
}

/// Where the camera last settled: see ``TrailMapFull/settled``.
private final class SettledCamera {
    var camera: MapCamera?
}

/// The map: the route, the hiker, the lock that keeps the hiker centered, and
/// what the crown and a drag have done to the camera since. It holds the
/// camera, which is written with every fix while the lock is on, so that
/// nothing above it is redrawn.
private struct TrailMapFull: View {
    /// How wide the buttons are drawn, and how strong their ring is, which is
    /// what keeps a circle findable over a light map.
    private static let buttonSize = 36.0
    private static let ringOpacity = 0.2
    /// The invisible target around each button: a circle drawn 52 pt wide would
    /// cover the trail, and one of 36 pt is hard to hit on a moving wrist.
    private static let buttonPadding = 8.0

    /// What a hiker might walk to. The default draws everything a city has.
    private static let hikingPointsOfInterest: [MKPointOfInterestCategory] = [
        .nationalPark, .park, .campground, .beach, .marina,
        .restroom, .parking, .publicTransport,
        .cafe, .restaurant, .hotel,
        .hospital, .fireStation, .police,
    ]

    /// Apple's map with its relief, and its roads muted behind the route.
    ///
    /// There is no satellite option, because on watchOS MapKit may draw the
    /// standard style in its place, as `MapStyle`'s documentation says:
    /// `.hybrid` came back pixel-identical on a simulator. Nor tiles of our
    /// own: `MKTileOverlay` and `MKMapView` are unavailable on watchOS.
    private static let hikingStyle: MapStyle = .standard(
        elevation: .realistic,
        emphasis: .muted,
        pointsOfInterest: .including(hikingPointsOfInterest)
    )

    let trail: WatchTrailPackage

    @Binding var isShowingFigures: Bool

    /// `.automatic` frames the whole route, one across ±180° included, where
    /// the extremes of the raw longitudes would frame the planet.
    @State private var camera: MapCameraPosition = .automatic

    /// The last camera the map settled on, so that unlocking leaves the view
    /// where the lock had it.
    ///
    /// A plain reference type, not a `@State` value: it is written once per fix
    /// while the lock is on, and a `@State` write redraws the map whether or
    /// not the body reads it.
    @State private var settled = SettledCamera()

    var body: some View {
        Map(position: $camera) {
            trailMapContent(
                coordinates: trail.mapCoordinates,
                walkedRuns: trail.walkedRuns,
                pausedStretches: trail.pausedStretches,
                tint: trail.mapTint
            )
        }
        .mapStyle(Self.hikingStyle)
        .accessibilityLabel("Map of \(trail.title)")
        .onMapCameraChange(frequency: .onEnd) { context in
            settled.camera = context.camera
            // MapKit takes the position off `.userLocation` itself when the
            // hiker drags or turns the crown, and the button must not claim a
            // lock that is gone.
            if camera.positionedByUser { lock = .off }
        }
        .overlay(alignment: .bottom) { buttons }
    }

    /// Whether the camera is locked to the hiker, and whether it turns with
    /// them. One button steps through all three, for want of room. Off when a
    /// trail opens, to show the whole route. North-up is a step of its own
    /// because it can be checked against a printed map.
    private enum Lock {
        case off, north, heading

        var next: Self {
            switch self {
            case .off: .north
            case .north: .heading
            case .heading: .off
            }
        }

        var symbol: String {
            switch self {
            case .off: "location"
            case .north: "location.fill"
            case .heading: "location.north.line.fill"
            }
        }

        var label: LocalizedStringKey {
            switch self {
            case .off: "Follow your location"
            case .north: "Turn the map as you hike"
            case .heading: "Stop following your location"
            }
        }

        var isOn: Bool { self != .off }
    }

    @State private var lock: Lock = .off

    /// Pushed to opposite corners: side by side they are one target to a cold
    /// finger.
    private var buttons: some View {
        HStack(spacing: 0) {
            button(
                symbol: lock.symbol,
                label: lock.label,
                tint: lock.isOn ? Color.accentColor : .primary
            ) {
                lock = lock.next
                // MapKit follows, not a re-centering of our own: it turns the
                // map by the heading its dot shows and stops when the hiker
                // drags.
                let fallback = settled.camera.map { MapCameraPosition.camera($0) } ?? .automatic
                camera = lock.isOn
                    ? .userLocation(followsHeading: lock == .heading, fallback: fallback)
                    : fallback
            }
            Spacer(minLength: 0)
            button(symbol: "list.bullet", label: "Trail figures", tint: .primary) {
                isShowingFigures = true
            }
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
    }

    private func button(
        symbol: String,
        label: LocalizedStringKey,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: Self.buttonSize, height: Self.buttonSize)
                .background(.ultraThinMaterial, in: .circle)
                .overlay(Circle().strokeBorder(.primary.opacity(Self.ringOpacity)))
                // A button whose label is an image takes its hit area from what
                // was drawn, so padding alone is transparent to a tap.
                .padding(Self.buttonPadding)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
