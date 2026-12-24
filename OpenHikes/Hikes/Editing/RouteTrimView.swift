//
//  RouteTrimView.swift
//  OpenHikes
//
//  *Edit Route* on any hike: cut the ends, take off what was not walked, answer
//  for the stretches matching left a question on, change a stretch or the whole
//  line, and put the original back.
//
//  **A walked line is never changed without saying so.** A trim guesses nothing
//  (``RouteTrim``). An answer is a line the recording itself came with
//  (``RouteAssembly``). A stretch drawn along another path is a guess, so it is
//  marked inferred, carries no times and is made only by hand (``RouteStep``).
//  *Revert to Original* undoes all of it, on any of the hiker's devices.
//
//  **Pushed, not presented**, so the sheet keeps its detent and the line stays
//  in view above it. The chart here and the handles there
//  (`MapRouteTrim.swift`) move the same two cuts.
//
//  **This body reads nothing that moves with a drag.** The cuts are read by the
//  chart, the figures, the offers and the Save button, each a view of its own.
//  ``SheetPresentation`` keeps the session, so a turn of the phone keeps the
//  cuts.
//

import CoreLocation
import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

struct RouteTrimView: View {
    let hike: Hike
    /// The hike's line, shared with its own screen — see ``ShownLine``.
    let line: ShownLine
    let session: RouteTrimSession
    /// Where the map reads the cuts from.
    let preview: RouteTrimPreview
    /// What an edit needs to replace the hike's workout, or `nil` on a launch
    /// with no Health.
    var health: HikeWorkoutAccess?
    /// Who draws a stretch along another path, and who knows the junctions:
    /// see ``RouteReroute``.
    var routing: RouteReroute.Services?
    /// Brings the whole line into view above the sheet, the first time this
    /// screen appears.
    var onFirstAppear: () -> Void = { /* no-op default */ }
    /// Brings one stretch into view above the sheet.
    var onShowStretch: ([CLLocationCoordinate2D]) -> Void = { _ in /* no-op default */ }
    /// Leaves the screen: once a save or a revert has landed, and with an alert
    /// that says the route cannot be edited here yet.
    var onDone: () -> Void = { /* no-op default */ }

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                RouteTrimChart(session: session, tint: hike.tintOpaque)
                RouteTrimFigures(session: session, hikeDistanceMeters: hike.distanceMeters)
                RouteTrimOffers(session: session)
                RouteStepsCard(session: session)
                RouteChecksCard(session: session) { id in
                    onShowStretch(session.line?.coordinates(ofCheck: id) ?? [])
                }
                RouteLooksGoodButton(session: session, confirm: confirm)
                RouteRevertRow(session: session, revert: revert)
                Text(
                    """
                    Drag either end of the route to cut it off, or hold the line on the map and pull it onto \
                    another path. The original is kept.
                    """
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
        .softScrollEdgeEffect(for: .top)
        // What the side panel stands as tall as — see ``SidePanelFit``.
        .fitsSidePanel()
        .navigationTitle("Edit Route")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                RouteTrimSaveButton(session: session, save: save)
            }
        }
        // An edit that lands while this screen is up, here or on the hiker's
        // other device, starts it over on the new line.
        .task(id: RouteTrimLineKey(line, edit: hike.routeEditData)) {
            let drawn = line.current?.route ?? []
            guard drawn.count > 1 else { return }
            session.routing = routing
            await session.load(RouteEditSources.reading(hike, drawn: drawn, in: modelContext.container))
        }
        .onAppear {
            session.show(on: preview)
            onFirstAppear()
        }
        .routeEditRefusal(of: session, onClose: onDone)
    }

    private var destination: RouteTrimSession.Destination {
        RouteTrimSession.Destination(hike: hike, context: modelContext, health: health, line: line)
    }

    private func save(tappedOn shown: Int) {
        let target = destination
        Task {
            if await session.save(to: target, tappedOn: shown) { onDone() }
        }
    }

    private func revert() {
        let target = destination
        Task {
            if await session.revert(in: target) { onDone() }
        }
    }

    private func confirm(tappedOn shown: Int) {
        let target = destination
        Task {
            if await session.confirmChecks(in: target, tappedOn: shown) { onDone() }
        }
    }
}

/// What the loading is keyed on: the line ``ShownLine`` has landed, compared
/// as ``WalkSummaryRouteKey`` compares it and for the same reason.
nonisolated struct RouteTrimLineKey: Equatable, Sendable {
    let route: [RouteCoordinate]
    /// ``Hike/routeEditData``.
    let edit: Data?

    @MainActor
    init(_ line: ShownLine, edit: Data?) {
        route = line.current?.route ?? []
        self.edit = edit
    }
}

/// *Save*, which is there to press once a cut or an answer has moved.
struct RouteTrimSaveButton: View {
    let session: RouteTrimSession
    /// Saves, over the sources the button was drawn over: see
    /// ``RouteTrimSession/save(to:tappedOn:)``.
    let save: (Int) -> Void

    var body: some View {
        // Read as the button is drawn, as ``RouteLooksGoodButton`` reads it.
        let shown = session.sourcesRevision
        RoleButton(.confirm, title: "Save") { save(shown) }
            .disabled(!session.hasChanges || session.isSaving || session.isMakingStep)
            .accessibilityIdentifier("route-trim-save")
    }
}

/// *Revert to Original*, while there is an original to go back to. Its own
/// view, so that ``RouteTrimSession/hasOriginal`` is not read by the screen.
struct RouteRevertRow: View {
    let session: RouteTrimSession
    let revert: () -> Void

    var body: some View {
        if session.hasOriginal {
            PlaceCardList {
                RouteRevertButton(session: session, revert: revert)
            }
        }
    }
}

/// *Revert to Original*, and the question it asks first.
struct RouteRevertButton: View {
    let session: RouteTrimSession
    let revert: () -> Void

    @State private var isConfirming = false

    var body: some View {
        Button {
            isConfirming = true
        } label: {
            PlaceCardActionLabel(
                title: String(localized: "Revert to Original"),
                systemImage: "arrow.uturn.backward"
            )
        }
        .buttonStyle(.plain)
        .disabled(session.isSaving)
        .accessibilityIdentifier("route-trim-revert")
        .confirmationDialog(
            "Revert to the original route?",
            isPresented: $isConfirming,
            titleVisibility: .visible
        ) {
            Button("Revert", role: .destructive, action: revert)
            Button("Cancel", role: .cancel) { /* the edit stays */ }
        } message: {
            Text("Everything that was cut off the route comes back.")
        }
    }
}

extension View {
    /// The alert for a refusal, whose *OK* calls `onClose` for one that
    /// ``RouteEditRefusal/closesTheEditor``. A modifier of its own, so that the
    /// screen does not read the refusal.
    func routeEditRefusal(of session: RouteTrimSession, onClose: @escaping () -> Void) -> some View {
        modifier(RouteEditRefusalAlert(session: session, onClose: onClose))
    }
}

private struct RouteEditRefusalAlert: ViewModifier {
    let session: RouteTrimSession
    let onClose: () -> Void

    func body(content: Content) -> some View {
        content.alert(
            session.refusal?.errorDescription ?? "",
            isPresented: Binding(
                get: { session.refusal != nil },
                set: { if !$0 { session.refusal = nil } }
            ),
            presenting: session.refusal
        ) { shown in
            Button("OK", role: .cancel) {
                // An edit from the hiker's other device can refuse a *Save* and
                // then the load, and the alert keeps the words it came up with.
                if shown.closesTheEditor || session.refusal?.closesTheEditor == true { onClose() }
            }
        } message: { refusal in
            Text(refusal.recoverySuggestion ?? "")
        }
    }
}
