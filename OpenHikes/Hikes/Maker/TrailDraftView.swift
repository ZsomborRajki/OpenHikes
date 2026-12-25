//
//  TrailDraftView.swift
//  OpenHikes
//
//  The maker: the sheet's half of drawing a trail. The map behind the sheet
//  is the canvas, so this is a pushed screen and never a modal over it.
//
//  The route is a list like the one in Apple Maps' directions. Every row can
//  be dragged and every stop swiped away, with no Edit mode, the open fields
//  included: a field is named by where it lands.
//
//  **The body reads ``TrailDraft/slots`` and nothing else that an answer or a
//  drag changes.** Rows, header and footer are views of their own that read
//  those.
//

import Foundation
import MapKit
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

struct TrailDraftView: View {
    let maker: TrailDraftController
    let completer: SearchCompleter
    let mapController: MapController
    var locationManager: LocationManager?
    /// Whether the camera is still to be taken to the drawing: once per push,
    /// so that closing the search sheet keeps the camera it moved
    /// (``SheetPresentation/claimsFirstFraming(of:)``).
    var claimsFirstFraming: () -> Bool
    var onClose: () -> Void
    var onSaved: (Hike) -> Void

    @Environment(\.modelContext) private var modelContext

    @State private var couldNotSave = false
    @State private var isConfirmingClose = false
    /// When the hiker asked to save. The trail is written as made at this
    /// instant, so the name a blank field is promised and the one it gets come
    /// from one reading of the clock.
    @State private var namingStartedAt: Date?
    @State private var name = TrailDraftName()
    /// Held here and not in the sheet that runs it: see
    /// ``TrailStopSearchRun``.
    @State private var search = TrailStopSearchRun()
    /// Not an `item:` presentation off ``TrailStopSearchRun/target``: swiping
    /// the sheet away does not change what it was about.
    @State private var isSearchingStop = false
    /// Whether an empty draft's two open fields have been dragged past each
    /// other.
    @State private var openFieldsSwapped = false

    private var draft: TrailDraft { maker.draft }

    var body: some View {
        List {
            Group {
                TrailTravelModePicker(maker: maker)
                TrailDrawingHint(tracing: maker.tracing)
                routeSection
                TrailDraftTips(draft: draft)

                // Withheld when this launch has no provider for the chosen
                // mode, where it could not change the line.
                if maker.canSnapToPaths {
                    TrailDraftSnapToggle(maker: maker)
                }

                TrailDraftMapSection(maker: maker)

                // Withheld with the pill it explains, on a launch with no place
                // source.
                if maker.finder.isAvailable {
                    TrailPlaceFilterSection(maker: maker)
                }
            }
            // A row that brings its own background, as the mode bar and the
            // place chips do, keeps it.
            .placeCardRows()
        }
        // The mode bar sits right under the title. A grouped list's own top
        // margin costs a row's height that the medium detent cannot spare.
        .contentMargins(.top, Self.topMargin, for: .scrollContent)
        // A grouped list otherwise paints an opaque grey over the sheet's
        // glass.
        .scrollContentBackground(.hidden)
        .fitsSidePanel()
        .trailStopReorderContainer { moveRows($0, before: $1) }
        // `MapSheet` calls `setEditing` from an `onChange(of:initial:)` that
        // runs while this screen is being built, so the restore from disk has
        // happened by the time this does.
        .onAppear(perform: frameTheDrawing)
        // On the screen's root: on a `Section` of a lazy `List` this would run
        // when the section scrolled out of view (``TrailStopSearchRun``).
        .onDisappear {
            search.end()
            completer.clear()
        }
        .navigationTitle("New Trail")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // The system back button pops this screen and keeps the draft, so it
        // asks nothing. The ✕ is where a hiker can discard instead.
        .toolbar {
            // Save and close share one glass pill, the ✕ outermost, as in Apple
            // Maps.
            ToolbarItemGroup(placement: .topBarTrailing) {
                RoleButton(.confirm, title: "Save", action: startNaming)
                    .disabled(!draft.canBeSaved)
                    .accessibilityIdentifier("trail-draft-save")
                RoleButton(.close, title: "Close", action: close)
                    .accessibilityIdentifier("trail-draft-close")
            }
        }
        .confirmationDialog(
            "Close this trail?",
            isPresented: $isConfirmingClose,
            titleVisibility: .visible
        ) {
            Button("Discard Trail", role: .destructive) {
                maker.discard()
                onClose()
            }
            // What Back does: the drawing comes back the next time the maker
            // opens.
            Button("Keep for Later", action: onClose)
            Button("Keep Drawing", role: .cancel) { /* stays */ }
        } message: {
            Text("Keep it for later and it will be here the next time you make a trail.")
        }
        .alert(
            "Name Your Trail",
            isPresented: $namingStartedAt.isPresent(),
            // Through the presentation and not the state above, which is
            // already `nil` when the action runs: an alert clears its
            // `isPresented` binding first.
            presenting: namingStartedAt
        ) { madeOn in
            TrailDraftNameField(
                name: name,
                placeholder: HikeTitle.drawn(name: nil, madeOn: madeOn)
            )
            // A turn later, deliberately. A save leads to a presentation, a
            // push or the refusal alert, and one asked for while this alert is
            // still dismissing gets dropped.
            Button("Save") { Task { save(madeOn: madeOn) } }
            Button("Cancel", role: .cancel) { /* the drawing stays */ }
        } message: { _ in
            Text("Give this trail a name, or leave it blank to keep the default.")
        }
        .alert("This trail couldn’t be saved.", isPresented: $couldNotSave) {
            Button("OK", role: .cancel) { /* dismisses */ }
        } message: {
            // Says the drawing is still there, because a failed save reads as
            // if it were gone.
            Text("Your drawing wasn’t lost. Check that the device has storage available, then save again.")
        }
        // It cannot be a push, which would take the canvas down under it.
        .sheet(isPresented: $isSearchingStop, onDismiss: search.end) {
            TrailStopSearchSheet(
                completer: completer,
                run: search,
                locationManager: locationManager,
                recents: maker.recents,
                onPick: place(_:),
                onClose: { isSearchingStop = false }
            )
        }
        .modifier(TrailPlaceSheetPresenter(maker: maker, mapController: mapController))
    }

    @ViewBuilder private var routeSection: some View {
        Section {
            // The rows are handed the draft and not values read off it, because
            // every leg that lands rewrites `legs`. One `ForEach` for every row,
            // open fields included: see `TrailStopReordering.swift`.
            let rows = shownRows
            ForEach(rows) { slot in
                row(slot, at: rows.firstIndex(of: slot) ?? 0)
            }
            .trailStopsReorderable(rows.map(\.id)) { moveRows($0, before: $1) }
            .listRowInsets(TrailStopRowView.rowInsets)
            .listRowSeparator(.hidden)
            TrailReturnRow(draft: draft) { returns in
                maker.setReturnsToStart(returns)
                HapticMoment.targetHit.play()
            }
            if draft.canBeSaved {
                TrailAddStopRow { searchForStop(.newStop) }
            }
            TrailDraftRetryRow(maker: maker)
        } header: {
            TrailDraftLineHeader(draft: draft, elevation: maker.elevation)
        } footer: {
            TrailDraftLineFooter(draft: draft)
        }
    }

    /// ``TrailDraft/slots``, and the one order the draft cannot hold: two empty
    /// fields dragged past each other. The list has to be told, or its data
    /// disagrees with where the finger left the rows.
    private var shownRows: [TrailStopSlot] {
        let slots = draft.slots
        let isEmpty = slots.allSatisfy { $0.waypointIndex == nil }
        return openFieldsSwapped && isEmpty ? slots.reversed() : slots
    }

    /// One view whatever the slot, with no `if` around it: see
    /// `TrailStopReordering.swift`.
    private func row(_ slot: TrailStopSlot, at position: Int) -> some View {
        let id = slot.stopID
        return TrailStopRowView(
            draft: draft,
            position: position,
            onStep: id == nil ? nil : { stepRow(slot.id, $0) },
            onSearch: { searchForStop(target(for: slot, at: position)) },
            selectedStop: { [maker] in
                if case .stop(let id) = maker.selection { id } else { nil }
            }
        )
        .swipeActions(edge: .trailing) {
            if let id {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    maker.removeStop(id: id)
                }
            }
        }
    }

    /// Two open fields and no point are the list's own to reorder.
    private func moveRows(_ sources: [String], before target: String?) {
        let shown = shownRows.map(\.id)
        let order = TrailStopSlot.rearranged(shown, moving: sources, before: target)
        guard order != shown else { return }
        HapticMoment.rowMoved.play()
        if draft.waypoints.isEmpty {
            openFieldsSwapped.toggle()
        } else {
            maker.arrangeRows(order)
        }
    }

    /// The stop the row holds, or the open field at that place in the list.
    private func target(for slot: TrailStopSlot, at position: Int) -> TrailStopSearchTarget {
        switch slot {
        case .open: .open(position == 0 ? .start : .end)
        case let .point(index, id): .existing(id: id, role: draft.role(ofWaypointAt: index))
        }
    }

    /// VoiceOver's *Move Up* and *Move Down*: the drag, one row at a time.
    private func stepRow(_ id: String, _ step: TrailStopStep) {
        guard let drop = TrailStopSlot.drop(in: shownRows.map(\.id), stepping: id, step) else { return }
        moveRows(drop.sources, before: drop.before)
    }

    /// How close the camera is brought to a picked place: wide enough to show
    /// the ground around it, where the line goes next.
    private static let pickedStopSpanMeters: CLLocationDistance = 1000

    /// Between the title and the mode bar.
    private static let topMargin: CGFloat = 4

    /// Takes the camera to whatever is already drawn, once per opening. To the
    /// **waypoints**, because a restored draft's legs are still straight, and
    /// bend later inside a frame that holds both their ends.
    private func frameTheDrawing() {
        guard claimsFirstFraming() else { return }
        mapController.showDrawnLine(draft.coordinates)
    }

    /// The place sheet goes first, because SwiftUI refuses two sheets from one
    /// screen.
    private func searchForStop(_ target: TrailStopSearchTarget) {
        maker.select(nil)
        search.begin(target, prefill: prefill(for: target))
        isSearchingStop = true
    }

    /// The name of the stop already in the row. Nothing for a stop nobody has
    /// named, because "Stop 2" is no place to search for.
    private func prefill(for target: TrailStopSearchTarget) -> String {
        guard case .existing(let id, _) = target,
              let index = draft.waypoints.firstIndex(where: { $0.id == id }) else { return "" }
        return draft.name(ofWaypointAt: index)
    }

    /// The target is read off the run, not captured when the row was tapped, so
    /// a sheet reopened on another row cannot deliver into the first.
    private func place(_ pick: TrailStopSearchPick) {
        let target = search.target
        switch target {
        case .existing(let id, _):
            maker.placeWaypoint(id, at: pick.clCoordinate, named: pick.name)
        case .newStop:
            // No leg and no reach: this row adds to the end, by the owner's
            // decision, even where the place is on the line.
            maker.addStop(at: pick.clCoordinate, named: pick.name)
        case .open(let role):
            maker.fill(role, at: pick.clCoordinate, named: pick.name)
        case nil:
            // The sheet was already on its way out.
            return
        }
        // Only once it has been put down.
        maker.recents.record(pick)
        HapticMoment.targetHit.play()
        if target?.landsOnAnEnd == true, draft.coordinates.count > 1 {
            // The waypoints, for the reason `frameTheDrawing()` gives.
            mapController.showDrawnLine(draft.coordinates)
        } else {
            mapController.show(
                MKCoordinateRegion(
                    center: pick.clCoordinate,
                    latitudinalMeters: Self.pickedStopSpanMeters,
                    longitudinalMeters: Self.pickedStopSpanMeters
                )
            )
        }
        isSearchingStop = false
    }

    private func close() {
        guard !draft.isEmpty else {
            maker.discard()
            onClose()
            return
        }
        isConfirmingClose = true
    }

    /// Asks what to call it, with the field blank. The placeholder shows what a
    /// blank field writes, and the same words typed in would have to be deleted
    /// first.
    private func startNaming() {
        name.clear()
        namingStartedAt = .now
    }

    /// A refused save leaves the drawing where it was, so that it can be saved
    /// again.
    private func save(madeOn date: Date) {
        guard let hike = TrailDraftSave.hike(
            from: draft,
            named: name.text,
            into: modelContext,
            madeOn: date,
            heights: maker.elevation.samples,
            keepingPlaces: maker.finder.filter.placesShown
        ) else {
            HapticMoment.outcomeFailed.play()
            couldNotSave = true
            return
        }
        // Not one of the walk's patterns, which are for a phone in a pocket: a
        // drawn trail has not been walked.
        HapticMoment.outcomeSucceeded.play()
        // Taken before the discard below deletes their files, and copied once
        // the hike is on screen, because the button must not wait for pictures
        // (``TrailDraftPhotoCopy``). None while the switch beside *Search This
        // Area* hides them, as with the places.
        let photos = maker.finder.filter.placesShown ? maker.photos.handOff() : nil
        maker.discard()
        if let photos {
            maker.photos.photoCopy.attach(photos, along: hike.route, to: hike)
        }
        name.clear()
        onSaved(hike)
    }

}
