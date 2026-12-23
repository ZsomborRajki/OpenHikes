//
//  HikePlaceAdder.swift
//  OpenHikes
//
//  *Add Place*: a place of the hiker's own, with its photographs, put on a
//  saved hike or on the walk being recorded. The pin stands still in the middle
//  of the map and the map moves under it: see `MapPlacePlacement.swift`.
//
//  - **Nothing reaches the hike before *Add*.** Photographs are held here and
//    filed through ``HikePhotoImport`` afterwards, so a cancelled form leaves
//    none behind. That is why the form has a camera and a picker of its own:
//    the map's pill files straight into the hike.
//  - **The photographs stand above the questions.** Below them, they are past
//    the foot of a landscape panel and of the sheet's middle detent, and one
//    that arrives is not seen.
//  - **What the form holds is ``HikePlaceAdderSession``'s**, because a rotation
//    replaces this view.
//  - **This body never reads the draft**, which changes with every keystroke.
//    The title, each field and the pin's claim are views that read their own
//    part of it: see ``HikePlaceDraft``.
//

import Algorithms
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

struct HikePlaceAdder: View {
    let hike: Hike
    /// The hike's line, which the pins are ordered along.
    let line: ShownLine
    let spot: HikePlaceSpot
    var placePins: TrailPlacePinController?
    /// Kept by the sheet: see ``HikePlaceAdderSession``.
    @Bindable var session: HikePlaceAdderSession
    /// Called with the new place's id once it and its photographs are on the
    /// hike.
    let onAdded: (UUID) -> Void
    let onCancel: () -> Void

    @Environment(\.modelContext) private var modelContext
    @AppStorage(.savePhotosToLibrary) private var savePhotosToLibrary: Bool

    /// What a photograph arriving scrolls to: see
    /// ``HikePlaceStagedPhotoArrival``.
    private static let stripID = "hike-place-adder-strip"

    var body: some View {
        // A reader and not a bound scroll position, so the hiker's own
        // scrolling writes nothing into this view.
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: StatCardMetrics.sectionSpacing) {
                    HikePlaceAdderHeader(draft: session.draft, spot: spot)
                    Text("Move the map to put the pin where the place is.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("hike-place-adder-placement-hint")
                    actions
                    HikePlaceStagedPhotoStrip(session: session)
                        .id(Self.stripID)
                        .background {
                            HikePlaceStagedPhotoArrival(session: session) {
                                withAnimation { scroller.scrollTo(Self.stripID) }
                            }
                        }
                    HikePlaceAdderFields(draft: session.draft)
                    HikePlaceAdderLocation(spot: spot, placePins: placePins)
                }
                .padding()
            }
        }
        .softScrollEdgeEffect(for: .top)
        .fitsSidePanel()
        .disabled(session.isAdding)
        .navigationTitle(Text("New Place"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // Left by Cancel or Add only: a back swipe would throw away a typed
        // name and the photographs.
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                RoleButton(.cancel, action: onCancel)
                    .disabled(session.isAdding)
                    .accessibilityIdentifier("hike-place-adder-cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                // A view of its own: a `.toolbar` closure is evaluated with the
                // body around it, so reading the staging count here would
                // re-run the form at every photograph's arrival.
                HikePlaceAdderAddButton(session: session, add: add)
            }
        }
        .background {
            HikePlaceAdderPinClaim(hike: hike, line: line, controller: placePins, draft: session.draft, spot: spot)
        }
        // Staged on the session, because a camera this form presented can
        // outlive this view by a turn of the phone.
        .photoCapturePickers(
            $session.capture,
            onCaptured: { frame in session.stage(frame) },
            onPicked: { items in session.stage(items) }
        )
        .photoCaptureAlerts($session.capture)
        .hikePlaceRefusalAlert($session.refusal)
        .onChange(of: session.capture.failure) { _, failure in
            guard failure == nil, let addedID = session.addedID else { return }
            onAdded(addedID)
        }
        .accessibilityIdentifier("hike-place-adder")
    }

    private var actions: some View {
        TrailPlaceActions {
            TrailPlacePhotoButtons(
                cameraIdentifier: "hike-place-adder-camera",
                libraryIdentifier: "hike-place-adder-library",
                onCamera: { Task { await openCamera() } },
                onLibrary: {
                    session.capture.pickedPhotos = []
                    session.capture.showLibraryPicker = true
                }
            )
        }
    }

    /// Opens this screen's own camera. Where there is none, a simulator, it
    /// says nothing.
    private func openCamera() async {
        switch await CameraAccess.request() {
        case .granted: session.capture.showCamera = true
        case .denied: session.capture.cameraAccessDenied = true
        case .unavailable: break
        }
    }

    /// Puts the place on the hike, files every held photograph under it, and
    /// opens it, after the alert if a photograph did not make it. A refused
    /// save leaves the form and its photographs as they were.
    private func add() {
        guard !session.isAdding, session.stagingCount == 0, hike.isAttached else { return }
        // Where the pin stands now, not where the form opened.
        let place = session.draft.place(at: placePins?.placement(of: spot) ?? spot)
        do throws(HikePlaceRefusal) {
            guard try HikePlaceChange.add(place, to: hike, in: modelContext) else { return }
        } catch {
            session.refusal = error
            return
        }
        session.isAdding = true
        let staged = session.photos
        let savesCaptures = savePhotosToLibrary
        Task {
            var failure: PhotoCaptureState.Failure?
            for photo in staged {
                guard hike.isAttached else { return }
                if let lost = await photo.file(
                    under: place,
                    of: hike,
                    savesCapturesToPhotoLibrary: savesCaptures
                ) {
                    // A lost capture outranks a failed import, which is still
                    // in the library.
                    if failure != .captureNotStored { failure = lost }
                }
            }
            session.isAdding = false
            guard let failure else {
                onAdded(place.id)
                return
            }
            session.addedID = place.id
            session.capture.failure = failure
        }
    }
}

/// Where the place will go. Its own view, so a settle of the map redraws these
/// rows and not the form.
private struct HikePlaceAdderLocation: View {
    let spot: HikePlaceSpot
    let placePins: TrailPlacePinController?

    var body: some View {
        TrailPlaceFactsAndLocation(facts: [], coordinate: (placePins?.placement(of: spot) ?? spot).coordinate)
    }
}

/// The form's title row. It reads the kind, for the badge, and leaves the name
/// to ``HikePlaceAdderTitle``, so a keystroke does not redraw the row.
private struct HikePlaceAdderHeader: View {
    let draft: HikePlaceDraft
    let spot: HikePlaceSpot

    var body: some View {
        let shown = draft.placeholder(at: spot).place
        PlaceCardHeader {
            TrailPlaceBadge(systemImage: shown.systemImageName, tint: shown.tint)
        } title: {
            HikePlaceAdderTitle(draft: draft)
        } subtitle: {
            Text("Added by you")
        }
    }
}

/// The name as the place will read: what was typed, or the kind's own when the
/// field is blank.
private struct HikePlaceAdderTitle: View {
    let draft: HikePlaceDraft

    var body: some View {
        Text(draft.displayName)
            .lineLimit(2)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("hike-place-adder-title")
    }
}

/// Name, kind and note: ``HikePlaceEditor``'s three questions. It reads none of
/// them: the body that makes a field's binding is re-run by every write through
/// it, so each row is a view that makes its own.
private struct HikePlaceAdderFields: View {
    let draft: HikePlaceDraft

    var body: some View {
        StatList(title: String(localized: "Details")) {
            HikePlaceAdderNameField(draft: draft)
            LabeledContent("Kind") {
                HikePlaceAdderKindPicker(draft: draft)
                    .labelsHidden()
            }
            .trailPlaceRow()
            HikePlaceAdderNoteField(draft: draft)
        }
    }
}

private struct HikePlaceAdderNameField: View {
    @Bindable var draft: HikePlaceDraft

    var body: some View {
        TextField("Name", text: $draft.name, prompt: Text(TrailPlace.unnamedName(for: draft.symbol)))
            .trailPlaceRow()
            .accessibilityIdentifier("hike-place-adder-name")
    }
}

/// The kind, which takes the name with it while the name is still the kind's
/// own: see ``HikePlaceDraft/setKind(_:)``. A binding's getter is read as it is
/// built, so this body reads the kind.
private struct HikePlaceAdderKindPicker: View {
    let draft: HikePlaceDraft

    var body: some View {
        TrailPlaceKindPicker(selection: Binding(get: { draft.symbol }, set: { draft.setKind($0) }))
    }
}

private struct HikePlaceAdderNoteField: View {
    @Bindable var draft: HikePlaceDraft

    var body: some View {
        TextField("Note", text: $draft.note, axis: .vertical)
            .lineLimit(1...6)
            .trailPlaceRow()
            .accessibilityIdentifier("hike-place-adder-note")
    }
}

/// The hike's pins with the new place's among them. Its own view, so that the
/// form does not read the kind.
private struct HikePlaceAdderPinClaim: View {
    let hike: Hike
    let line: ShownLine
    let controller: TrailPlacePinController?
    let draft: HikePlaceDraft
    let spot: HikePlaceSpot

    var body: some View {
        HikePlacePinClaim(hike: hike, controller: controller, line: line, placeholder: draft.placeholder(at: spot))
    }
}

/// *Add*, or a spinner while photographs are being read into the strip or filed
/// under the new place.
private struct HikePlaceAdderAddButton: View {
    let session: HikePlaceAdderSession
    let add: () -> Void

    var body: some View {
        if session.isAdding || session.stagingCount > 0 {
            ProgressView()
        } else {
            RoleButton(.confirm, title: "Add", action: add)
                .accessibilityIdentifier("hike-place-adder-add")
        }
    }
}

/// Brings the strip wholly into view as a photograph arrives in it, because the
/// foot of a landscape panel cuts across it. The smallest scroll, which leaves
/// *Take Photo* on screen for the next one. Its own view, so an arrival re-runs
/// this and not the form.
private struct HikePlaceStagedPhotoArrival: View {
    let session: HikePlaceAdderSession
    let reveal: () -> Void

    var body: some View {
        Color.clear
            .onChange(of: session.photos.count) { held, holding in
                if holding > held { reveal() }
            }
    }
}

/// The photographs *Add Place* is holding, each with a way to take it back. Its
/// own view, reading them off the session, so one arriving redraws the strip
/// and not the form.
private struct HikePlaceStagedPhotoStrip: View {
    /// Dark enough for the white cross to read over a bright sky.
    private static let scrimOpacity = 0.6
    private static let removeInset: CGFloat = 4
    /// A photograph no thumbnail could be made of.
    private static let pendingOpacity = 0.2

    let session: HikePlaceAdderSession

    var body: some View {
        let photos = session.photos
        VStack(alignment: .leading, spacing: 8) {
            Text("Photos")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if photos.isEmpty {
                Text("No photos yet. Take one here, or add some from your library.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ScrollViewReader { tiles in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: PhotoTileMetrics.spacing) {
                            ForEach(photos.indexed(), id: \.element.id) { index, photo in
                                tile(photo, label: String(localized: "Photo \(index + 1) of \(photos.count)"))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollIndicators(.hidden)
                    .accessibilityIdentifier("hike-place-adder-photos")
                    // The newest goes on the end, which can be past the edge of
                    // a landscape panel.
                    .onChange(of: photos.last?.id) { _, newest in
                        guard let newest else { return }
                        withAnimation { tiles.scrollTo(newest) }
                    }
                }
            }
        }
    }

    private func tile(_ photo: HikePlaceStagedPhoto, label: String) -> some View {
        thumbnail(photo)
            .frame(width: PhotoTileMetrics.stripTileSize, height: PhotoTileMetrics.stripTileSize)
            .photoTileClip(cornerRadius: PhotoTileMetrics.cornerRadius)
            .overlay(alignment: .topTrailing) {
                Button("Remove Photo", systemImage: "xmark.circle.fill") { session.remove(photo.id) }
                    .labelStyle(.iconOnly)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(Self.scrimOpacity))
                    .font(.title3)
                    .padding(Self.removeInset)
                    .accessibilityLabel(Text("Remove \(label)"))
                    .accessibilityIdentifier("hike-place-adder-remove-photo")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(label))
    }

    @ViewBuilder
    private func thumbnail(_ photo: HikePlaceStagedPhoto) -> some View {
        #if canImport(UIKit)
        if let image = photo.thumbnail {
            Image(uiImage: image).resizable().scaledToFill().accessibilityHidden(true)
        } else {
            Color.secondary.opacity(Self.pendingOpacity)
        }
        #else
        Color.secondary.opacity(Self.pendingOpacity)
        #endif
    }
}
