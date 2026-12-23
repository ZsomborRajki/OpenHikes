//
//  TrailDraftView.swift
//  OpenHikes
//
//  The maker: the sheet's half of drawing a trail. The map behind the sheet
//  is the canvas, so this is a pushed screen and never a modal over it.
//
//  The route is a list like the one in Apple Maps' directions. Every row can
//  be dragged and every stop swiped away, with no Edit mode, the open fields
//  included: a field is named by where it lands. A tap on a row opens
//  ``TrailStopSearchSheet`` on it. The map is the other way in, through
//  ``TrailPlaceSheet``.
//
//  **The body reads ``TrailDraft/slots`` and nothing else that an answer or a
//  drag changes.** Rows, header and footer are views of their own that read
//  those.
//
//  Every edit goes through ``TrailDraftController``, which also writes the
//  draft down.
//
//  No `@Environment(\.dismiss)` here: see ``DismissButton`` for what it
//  costs. Close and save are callbacks from the sheet.
//

import Foundation
import MapKit
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

struct TrailDraftView: View {
    let maker: TrailDraftController
    /// For the search sheet a stop row opens. The map feeds it the region in
    /// view, so suggestions are near what the hiker is looking at.
    let completer: SearchCompleter
    /// Moves the camera to a picked place.
    let mapController: MapController
    /// For the search sheet's *My Location* row, which stays disabled when this
    /// is `nil`.
    var locationManager: LocationManager?
    /// Whether the camera is still to be taken to the drawing: once per push,
    /// so that closing the search sheet keeps the camera it moved. Not this
    /// screen's `@State`, which a rotation drops
    /// (``SheetPresentation/claimsFirstFraming(of:)``).
    var claimsFirstFraming: () -> Bool
    var onClose: () -> Void
    var onSaved: (Hike) -> Void

    @Environment(\.modelContext) private var modelContext

    /// Why the last save did not go through.
    @State private var refusal: TrailDraftRefusal?
    /// Whether the ✕ is asking what to do with the drawing.
    @State private var isConfirmingClose = false
    /// When the hiker asked to save, and `nil` when they have not. The trail is
    /// written as made at this instant, so the name a blank field is promised
    /// and the one it gets come from one reading of the clock.
    @State private var namingStartedAt: Date?
    /// What is being typed into that alert. A reference type, so that a
    /// keystroke does not rebuild this screen.
    @State private var name = TrailDraftName()
    /// The stop search, held here and not in the sheet that runs it
    /// (``TrailStopSearchRun``).
    @State private var search = TrailStopSearchRun()
    /// Whether the search sheet is up. Not an `item:` presentation off
    /// ``TrailStopSearchRun/target``: swiping the sheet away does not change
    /// what it was about.
    @State private var isSearchingStop = false
    /// Whether an empty draft's two open fields have been dragged past each
    /// other. See ``shownRows``.
    @State private var openFieldsSwapped = false

    private var draft: TrailDraft { maker.draft }

    var body: some View {
        List {
            Group {
                TrailTravelModePicker(maker: maker)
                // What a finger does on the map while drawing is on.
                TrailDrawingHint(tracing: maker.tracing)
                routeSection
                // The gestures the map answers to, once.
                TrailDraftTips(draft: draft)

                // Withheld when this launch has no provider for the chosen
                // mode, where it could not change the line.
                if maker.canSnapToPaths {
                    TrailDraftSnapToggle(maker: maker)
                }

                // The line's colors, once it has some.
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
        // What the side panel stands as tall as.
        .fitsSidePanel()
        // The container the rows' `reorderable()` hands a drop to on iOS 27
        // (`TrailStopReordering.swift`).
        .trailStopReorderContainer { moveRows($0, before: $1) }
        // **The camera goes to the drawing that is already there**, or a hiker
        // who comes back to it finds their points off the edge of the map.
        //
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
        // On this screen, inside the sheet's contents: *Present modals from
        // inside the sheet's contents* in `AGENTS.md`.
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
        .alert(isPresented: $refusal.isPresent(), error: refusal) {
            Button("OK", role: .cancel) { /* dismisses */ }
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
        // What a tap on the map opens.
        .modifier(TrailPlaceSheetPresenter(maker: maker, mapController: mapController))
    }

    /// The route, and the row that adds a stop to it.
    @ViewBuilder private var routeSection: some View {
        Section {
            // The rows are handed the draft and not values read off it, because
            // every leg that lands rewrites `legs`. The only thing read here is
            // ``TrailDraft/slots``, which changes when a row comes or goes.
            //
            // One `ForEach` for every row, open fields included: with a second
            // one in the section, even an empty one, a short drag lands in the
            // wrong place (`TrailStopReordering.swift`).
            let rows = shownRows
            ForEach(rows) { slot in
                row(slot, at: rows.firstIndex(of: slot) ?? 0)
            }
            .trailStopsReorderable(rows.map(\.id)) { moveRows($0, before: $1) }
            .listRowInsets(TrailStopRowView.rowInsets)
            .listRowSeparator(.hidden)
            // The way back to the start. No row of the `ForEach` above, because
            // nothing reorders it.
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

    /// One row of the route. One view whatever the slot, with no `if` around
    /// it: a `ForEach` of conditional rows moves a row on screen and never
    /// reports the move (`TrailStopReordering.swift`).
    private func row(_ slot: TrailStopSlot, at position: Int) -> some View {
        let id = slot.stopID
        return TrailStopRowView(
            draft: draft,
            position: position,
            onStep: id.map { id in { adjustWaypoint(id, direction: $0) } },
            onSearch: { searchForStop(target(for: slot, at: position)) },
            // Read by the row, in its own body.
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

    /// A drop: the rows as the list now stands, handed to the draft. Two open
    /// fields and no point are the list's own to reorder.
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

    /// What a row's search fills: the stop it holds, or the open field at that
    /// place in the list.
    private func target(for slot: TrailStopSlot, at position: Int) -> TrailStopSearchTarget {
        switch slot {
        case .open: .open(position == 0 ? .start : .end)
        case let .point(index, id): .existing(id: id, role: draft.role(ofWaypointAt: index))
        }
    }

    /// VoiceOver's *Move Up* and *Move Down*, one row at a time.
    private func adjustWaypoint(_ sourceID: UUID, direction: AccessibilityAdjustmentDirection) {
        let waypoints = draft.waypoints
        guard let sourceIndex = waypoints.firstIndex(where: { $0.id == sourceID }) else { return }

        switch direction {
        case .decrement:
            guard sourceIndex > waypoints.startIndex else { return }
            reorderWaypoint(sourceID, before: waypoints[sourceIndex - 1].id)
        case .increment:
            guard sourceIndex < waypoints.index(before: waypoints.endIndex) else { return }
            let afterNextIndex = sourceIndex + 2
            let targetID = waypoints.indices.contains(afterNextIndex) ? waypoints[afterNextIndex].id : nil
            reorderWaypoint(sourceID, before: targetID)
        @unknown default:
            return
        }
    }

    /// Moves a stop immediately before `targetID`, or to the end for `nil`.
    private func reorderWaypoint(_ sourceID: UUID, before targetID: UUID?) {
        guard
            let sourceIndex = draft.waypoints.firstIndex(where: { $0.id == sourceID })
        else { return }

        let destinationIndex: Int
        if let targetID {
            guard let index = draft.waypoints.firstIndex(where: { $0.id == targetID }) else {
                return
            }
            destinationIndex = index
        } else {
            destinationIndex = draft.waypoints.endIndex
        }

        // A move offset names the insertion point before the source is removed,
        // so both of these leave the row in place.
        guard sourceIndex != destinationIndex, sourceIndex + 1 != destinationIndex else {
            return
        }

        HapticMoment.rowMoved.play()
        maker.reorderWaypoints(
            fromOffsets: IndexSet(integer: sourceIndex),
            toOffset: destinationIndex
        )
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

    /// Opens the search sheet on a row. The place sheet goes first, because
    /// SwiftUI refuses two sheets from one screen.
    private func searchForStop(_ target: TrailStopSearchTarget) {
        maker.select(nil)
        search.begin(target, prefill: prefill(for: target))
        isSearchingStop = true
    }

    /// What the search field opens holding: the name of the stop already in the
    /// row. Nothing for a stop nobody has named, because "Stop 2" is no place
    /// to search for.
    private func prefill(for target: TrailStopSearchTarget) -> String {
        guard case .existing(let id, _) = target,
              let index = draft.waypoints.firstIndex(where: { $0.id == id }) else { return "" }
        return draft.name(ofWaypointAt: index)
    }

    /// Puts the place the sheet found into the row it was opened from, and
    /// takes the camera there, or to the whole line when it put down an end of
    /// one (``TrailStopSearchTarget/landsOnAnEnd``).
    ///
    /// The target is read off the run, not captured when the row was tapped, so
    /// a sheet reopened on another row cannot deliver into the first.
    private func place(_ pick: TrailStopSearchPick) {
        let target = search.target
        switch target {
        case .existing(let id, _):
            maker.placeWaypoint(id, at: pick.clCoordinate, named: pick.name)
        case .newStop:
            maker.appendWaypoint(at: pick.clCoordinate, named: pick.name)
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

    /// The ✕: closes the maker, asking first only when there is a drawing.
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

    /// Writes the trail as an ordinary hike and hands it to the sheet, which
    /// opens its screen.
    private func save(madeOn date: Date) {
        finish(TrailDraftSave.hike(
            from: draft,
            named: name.text,
            into: modelContext,
            madeOn: date,
            // Used only if they are still about this line. Nothing here waits
            // for heights that have not landed.
            heights: maker.elevation.samples,
            keepingPlaces: maker.finder.filter.placesShown
        ))
    }

    /// What the save comes to. A refusal leaves the drawing where it was, so
    /// that it can be saved again.
    private func finish(_ outcome: TrailDraftSaveOutcome) {
        switch outcome {
        case .saved(let hike):
            // Not one of the walk's patterns, which are for a phone in a
            // pocket: a drawn trail has not been walked.
            HapticMoment.outcomeSucceeded.play()
            // Taken before the discard below deletes their files, and copied
            // into the hike once it is on screen, because the button must not
            // wait for pictures. None while the switch beside *Search This
            // Area* hides them, as with the places. The map's alert says which
            // it missed, and outlives this screen (``TrailDraftPhotoCopy``).
            let photos = maker.finder.filter.placesShown ? maker.photos.handOff() : nil
            maker.discard()
            if let photos {
                maker.photos.photoCopy.attach(photos, along: hike.route, to: hike)
            }
            name.clear()
            onSaved(hike)
        case .refused(let refused):
            HapticMoment.outcomeFailed.play()
            refusal = refused
        }
    }

}
