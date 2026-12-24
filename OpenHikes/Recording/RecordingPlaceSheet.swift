//
//  RecordingPlaceSheet.swift
//  OpenHikes
//
//  *Add Place*, while a walk is being recorded: mark where you are standing,
//  as the thing OpenStreetMap says is here or as a place of your own.
//
//  What OpenStreetMap has within reach comes first
//  (``NearbyPlaceSuggestions``), because it arrives with its name, kind,
//  height and link. Adding one opens the place's own screen, where the camera
//  files what it takes under the place.
//
//  *Your own place* never waits on that search. It closes the sheet and opens
//  ``HikePlaceAdder`` over the bare map, because the place a hiker marks is
//  often one they have just walked past.

import CoreLocation
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI
import TipKit

/// The glyphs of *Add Place* and *Places Nearby*, named once because the
/// first-run tips about them draw them too: see ``AddPlaceTip`` and
/// ``PlacesNearbyTip``.
nonisolated enum RecordingPlaceSymbols {
    static let addPlace = "mappin.and.ellipse"
    static let placesNearby = "binoculars"
}

struct RecordingPlaceSheet: View {
    let hike: Hike
    /// Where the hiker was standing when they tapped *Add Place*, held and not
    /// followed.
    ///
    /// `nil` while the walk has no fix of its own, as after a Resume until the
    /// next one lands. Nothing can be marked then, but *Places Nearby* is
    /// still offered.
    let coordinate: CLLocationCoordinate2D?
    /// `nil` for a launch that must not ask OpenStreetMap, which offers only
    /// the hiker's own place.
    var source: (any TrailPointSourcing)?
    /// Called with the new place's id once it is on the hike.
    let onAdded: (UUID) -> Void
    /// Called with ``coordinate`` once the sheet is going, to open the form
    /// that places one of the hiker's own there.
    let onAddOwn: (CLLocationCoordinate2D) -> Void
    /// Called once the sheet is going, to open *Places Nearby*, or `nil` for a
    /// launch that must not ask OpenStreetMap, which offers no row.
    var onFindNearby: (() -> Void)?

    @Environment(\.modelContext) private var modelContext
    @State private var finder = NearbyPlaceFinder()
    /// Set when adding a mapped place was refused. The sheet stays up under
    /// it, so adding again is the retry.
    @State private var refusal: HikePlaceRefusal?
    /// Why the sheet is closing, once it is. The map is told only once the
    /// sheet has gone, so that a screen pushed in answer does not open under
    /// it.
    @State private var exit: Exit?

    @Environment(\.appTips) private var tips

    private enum Exit: Equatable {
        case addOwn
        case findNearby
        /// The place to open, if the add found one.
        case opened(UUID?)
    }

    var body: some View {
        NavigationStack {
            Form {
                if onFindNearby != nil { nearbySection }
                if let coordinate {
                    if source != nil { mappedSection(at: coordinate) }
                    ownSection
                } else {
                    noSpotSection
                }
            }
            .navigationTitle("Add Place")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DismissButton(role: .cancel)
                }
            }
            .hikePlaceRefusalAlert($refusal)
        }
        .dismiss(after: exit) { exit in
            switch exit {
            case .addOwn: if let coordinate { onAddOwn(coordinate) }
            case .findNearby: onFindNearby?()
            case .opened(let id): if let id { onAdded(id) }
            }
        }
        .task {
            guard let source, let coordinate else { return }
            finder.start(around: coordinate, held: hike.places, from: source)
        }
        .onDisappear { finder.cancel() }
        .accessibilityIdentifier("recording-place-sheet")
    }

    private func mappedSection(at coordinate: CLLocationCoordinate2D) -> some View {
        Section {
            ForEach(finder.suggestions) { entry in
                if entry.isAdded {
                    mappedRow(entry, from: coordinate)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("recording-place-added")
                } else {
                    Button { add(entry.row.place) } label: {
                        // Or a tap between the name and the distance is lost.
                        mappedRow(entry, from: coordinate).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("recording-place-suggestion")
                }
            }
            if !finder.offersPlace { searchRow }
        } header: {
            Text("Mapped Here")
        } footer: {
            if case .failed(let outage) = finder.phase, finder.offersPlace {
                Text(TrailPointNotice.outage(outage).caption.text)
            }
        }
    }

    private func mappedRow(_ entry: TrailPlaceAroundEntry, from coordinate: CLLocationCoordinate2D) -> some View {
        HStack(spacing: 12) {
            TrailPlaceRowView(row: entry.row)
            Text(Self.distance(from: coordinate, to: entry.row.place))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if entry.isAdded { PlaceOnHikeMark() }
        }
    }

    /// How the search stands, while the list has nothing to add.
    @ViewBuilder private var searchRow: some View {
        switch finder.phase {
        case .idle, .searching:
            HStack(spacing: 8) {
                ProgressView()
                Text("Looking on OpenStreetMap…").foregroundStyle(.secondary)
            }
        case .found:
            if finder.suggestions.isEmpty {
                Text("Nothing mapped right here.")
                    .foregroundStyle(.secondary)
            }
        case .failed(let outage):
            Text(TrailPointNotice.outage(outage).caption.text)
                .foregroundStyle(.secondary)
        }
    }

    /// What is around, ahead of the spot underfoot. Its first-run tip shows
    /// once *Add Place*'s has gone, which opening this sheet retires.
    private var nearbySection: some View {
        Section {
            if let tip = tips?.recording.currentTip as? PlacesNearbyTip {
                TipView(tip).tipImageStyle(Color.primary)
            }
            Button("Places Nearby", systemImage: RecordingPlaceSymbols.placesNearby) {
                tips?.used(PlacesNearbyTip())
                exit = .findNearby
            }
            .accessibilityIdentifier("recording-places-nearby")
        }
    }

    /// What stands where the marking would, while there is no spot to mark.
    private var noSpotSection: some View {
        Section {
            Text("A place is marked where you are standing. Try again once the hike has a location.")
                .foregroundStyle(.secondary)
        } header: {
            Text("No Location Yet")
        }
    }

    private var ownSection: some View {
        Section {
            Button("Add Your Own Place", systemImage: RecordingPlaceSymbols.addPlace) {
                exit = .addOwn
            }
            .accessibilityIdentifier("recording-place-add-own")
        } header: {
            Text("Your Own Place")
        } footer: {
            Text("Put it on the map where it is, then name it and add photos.")
        }
    }

    /// Puts the place on the walk and opens it, or opens the one the walk
    /// already has. A refused save leaves the sheet up.
    private func add(_ place: TrailPlace) {
        let added: Bool
        do throws(HikePlaceRefusal) {
            added = try HikePlaceChange.add(place, to: hike, in: modelContext)
        } catch {
            refusal = error
            return
        }
        guard added else {
            let held = hike.places.first { held in
                guard let osm = place.osm, let other = held.osm else { return false }
                return osm.isSameElement(as: other)
            }
            exit = .opened(held?.id)
            return
        }
        exit = .opened(place.id)
    }

    private static func distance(from coordinate: CLLocationCoordinate2D, to place: TrailPlace) -> String {
        let meters = RouteGeometry.distanceMeters(from: coordinate, to: place.clCoordinate)
        return HikeFormat.length(meters)
    }
}

extension View {
    /// *Add Place* on the camera pill while `recorder` has a walk under way,
    /// and the sheet it opens. Claims the pill for the walk's photographs too.
    ///
    /// - Parameters:
    ///   - photoCapture: The pill's controller, or `nil` for a preview, which
    ///     offers no pill at all.
    ///   - onAdded: Called with the walk and the new place once it is on the
    ///     walk.
    ///   - onAddOwn: Called with the walk and where the hiker stood, to open
    ///     ``HikePlaceAdder``.
    ///   - onFindNearby: Opens ``HikePlacesNearbyView`` for the walk, or `nil`
    ///     for a launch that must not ask OpenStreetMap, which offers no row.
    func recordingAddPlace(
        recorder: HikeRecorder,
        photoCapture: PhotoCaptureController?,
        source: (any TrailPointSourcing)?,
        onAdded: @escaping (Hike, UUID) -> Void,
        onAddOwn: @escaping (Hike, CLLocationCoordinate2D) -> Void,
        onFindNearby: ((Hike) -> Void)? = nil
    ) -> some View {
        modifier(RecordingAddPlace(
            recorder: recorder,
            photoCapture: photoCapture,
            source: source,
            onAdded: onAdded,
            onAddOwn: onAddOwn,
            onFindNearby: onFindNearby
        ))
    }
}

/// The first-run tip about *Add Place* (``AppTips``), at the top of the
/// recording screen. Inline and in the screen's own content, never a popover
/// or a `safeAreaInset`: see *First-run tips* and *Render isolation, in
/// practice* in `AGENTS.md`.
///
/// Only once the walk has a fix, because there is nothing to mark before. A
/// view of its own, so that the phase and the group are read here and not in
/// `RecordingView`'s body.
struct RecordingPlaceTips: View {
    let recorder: HikeRecorder

    @Environment(\.appTips) private var tips

    var body: some View {
        if recorder.phase == .recording, let tip = tips?.recording.currentTip as? AddPlaceTip {
            TipView(tip)
                // The glyph in its button's colour, as on the map's cards
                // (``MapTipCardView``).
                .tipImageStyle(Color.primary)
                .padding([.horizontal, .top])
        }
    }
}

/// The pill's claim, the sheet and the one refusal.
private struct RecordingAddPlace: ViewModifier {
    /// Where *Add Place* was tapped, and on which walk.
    private struct Spot: Identifiable {
        let id = UUID()
        let hike: Hike
        let coordinate: CLLocationCoordinate2D?
    }

    let recorder: HikeRecorder
    let photoCapture: PhotoCaptureController?
    let source: (any TrailPointSourcing)?
    let onAdded: (Hike, UUID) -> Void
    let onAddOwn: (Hike, CLLocationCoordinate2D) -> Void
    let onFindNearby: ((Hike) -> Void)?

    /// *Add Place*'s tip is retired from here when the pill's button is used.
    @Environment(\.appTips) private var tips
    @State private var spot: Spot?
    @State private var isMissingLocation = false

    func body(content: Content) -> some View {
        content
            // Each photo is pinned where the walk was when its shutter fired,
            // read from the recorder's own fixes, because the draft's `route`
            // is only written at Stop: see
            // ``HikeRecorder/photoCoordinate(atShutter:)``. The pill's *Add
            // Place* opens the sheet below, not the form a saved hike's opens.
            .photoCaptureSubject(photoCapture, for: recorder.currentHike, placeRequest: addPlace) { shutter in
                recorder.photoCoordinate(atShutter: shutter)
            }
            .sheet(item: $spot) { spot in
                RecordingPlaceSheet(
                    hike: spot.hike,
                    coordinate: spot.coordinate,
                    source: source,
                    onAdded: { placeID in onAdded(spot.hike, placeID) },
                    onAddOwn: { coordinate in onAddOwn(spot.hike, coordinate) },
                    onFindNearby: onFindNearby.map { find in { find(spot.hike) } }
                )
            }
            .alert("No Location Yet", isPresented: $isMissingLocation) {
                Button("OK", role: .cancel) { /* no-op */ }
            } message: {
                Text("A place is marked where you are standing. Try again once the hike has a location.")
            }
    }

    /// Marks the spot at the tap, off the recorder's last accepted fix, as a
    /// photograph would be. Without one the sheet still opens for *Places
    /// Nearby*, and only with nothing to offer is the hiker told instead.
    private func addPlace() {
        tips?.used(AddPlaceTip())
        let coordinate = PhotoTrailAnchor.recordingCoordinate(recorder.lastAcceptedPoint)
        guard recorder.isActive, let hike = recorder.currentHike, coordinate != nil || onFindNearby != nil else {
            isMissingLocation = true
            return
        }
        spot = Spot(hike: hike, coordinate: coordinate)
    }
}
