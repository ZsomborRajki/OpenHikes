//
//  TrailStopSearch.swift
//  OpenHikes
//
//  Finding a place, and putting it in the row the search was started from.
//  The camera follows, so every search ends in the route as well as on the
//  map.
//
//  **The list is the completer's, and MapKit is searched on the tap.** A
//  `MKLocalSearchCompleter` answers each keystroke with a title and an
//  address, and has no coordinate, so one `MKLocalSearch` runs per place
//  chosen and none per character.
//
//  **The completer is the map's**, fed the region in view, so a hiker drawing
//  in Bavaria is offered Bavaria. It is shared with ``MapSheet``'s own field,
//  so this sheet clears it on the way out.
//

import CoreLocation
import MapKit
import Observation
import OpenHikesShared
import SwiftUI

/// A field, the places it finds, and the hiker's own position.
struct TrailStopSearchSheet: View {
    /// Shared with the map. See the file header.
    let completer: SearchCompleter
    /// Held by the screen, for the reason ``TrailStopSearchRun`` gives.
    let run: TrailStopSearchRun
    /// For the *My Location* row, which waits, disabled, when this is `nil`.
    var locationManager: LocationManager?
    /// The places picked here before, shown while nothing has been typed.
    let recents: TrailStopRecents
    var onPick: (TrailStopSearchPick) -> Void
    var onClose: () -> Void

    @State private var query = ""
    /// The field's selection: all of what it opened holding, so a keystroke
    /// replaces it.
    @State private var selection: TextSelection?
    /// Once per presentation, so that focusing the field again later does not
    /// select over the hiker's typing.
    @State private var hasSelectedPrefill = false
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                queryField
                // The text a row opens holding counts as nothing typed: it is a
                // place already chosen, and the hiker has not searched yet.
                if query.isEmpty || query == run.prefill {
                    TrailStopRecentsSection(recents: recents, locationManager: locationManager, onPick: onPick)
                }
                suggestions
                if run.didFail { failureRow }
            }
            .navigationTitle(run.target?.title ?? String(localized: "Add Stop"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RoleButton(.cancel, action: onClose)
                        .accessibilityIdentifier("trail-stop-search-cancel")
                }
            }
            // `onAppear`, because a `@FocusState` set before the field is in
            // the hierarchy is set on nothing.
            //
            // **A row that already holds a place opens with it in the field**,
            // as in Apple Maps, and selected whole.
            .onAppear {
                query = run.prefill
                isFocused = true
            }
            // The shared completer is given back. On the `NavigationStack` and
            // not on a row, because a `List` is lazy.
            .onDisappear {
                run.cancel()
                completer.clear()
            }
        }
    }

    @ViewBuilder private var queryField: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search for a place", text: $query, selection: $selection)
                    .accessibilityIdentifier("trail-stop-search-field")
                    .focused($isFocused)
                    // A field can hold a selection only once it has the
                    // keyboard.
                    .onChange(of: isFocused) { _, focused in
                        guard focused, !hasSelectedPrefill, !query.isEmpty else { return }
                        hasSelectedPrefill = true
                        selection = TextSelection(range: query.startIndex..<query.endIndex)
                    }
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onChange(of: query) { _, value in
                        run.cancel()
                        // The opening text is not a search.
                        completer.update(query: value == run.prefill ? "" : value)
                    }
                    #if os(iOS)
                    .textInputAutocapitalization(.words)
                    #endif
            }
        }
    }

    @ViewBuilder private var suggestions: some View {
        Section {
            ForEach(completer.suggestions, id: \.self) { suggestion in
                Button { pick(suggestion) } label: {
                    row(for: suggestion)
                }
                .buttonStyle(.plain)
                // A second tap while one place is being resolved would leave
                // two searches racing to fill one row.
                .disabled(run.resolving != nil)
            }
        }
    }

    private func row(for suggestion: MKLocalSearchCompletion) -> some View {
        PlaceSearchRow(
            systemImage: "mappin.circle.fill",
            title: suggestion.title,
            subtitle: suggestion.subtitle
        ) {
            if run.resolving == suggestion {
                ProgressView()
                    #if os(iOS)
                    .controlSize(.small)
                    #endif
            }
        }
    }

    @ViewBuilder private var failureRow: some View {
        Section {
            Label("That place couldn’t be found. Try another search.", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("trail-stop-search-failed")
        }
    }

    /// **The field is not written with what was tapped.** That would fire the
    /// `onChange` above, which cancels the resolve this tap has just started.
    /// The suggestions stay, so a resolve that fails leaves the hiker at the
    /// list, with the reason under it.
    private func pick(_ suggestion: MKLocalSearchCompletion) {
        isFocused = false
        run.resolve(suggestion, near: completer.region, deliver: onPick)
    }
}

/// *Recents*: where the hiker is, and then the places picked here before,
/// newest first. Its own `View`, so that a recent coming or going does not
/// re-render the field.
private struct TrailStopRecentsSection: View {
    let recents: TrailStopRecents
    /// `nil` for a launch with no location.
    var locationManager: LocationManager?
    var onPick: (TrailStopSearchPick) -> Void

    var body: some View {
        Section("Recents") {
            myLocationRow
            ForEach(recents.entries) { recent in
                Button { onPick(recent.pick) } label: {
                    row(for: recent)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("trail-stop-search-recent")
            }
            .onDelete { offsets in recents.remove(atOffsets: offsets) }
        }
    }

    /// Where the hiker is, **always the first row**. Until there is a fix it
    /// says so and is disabled. It reads ``LocationManager/hasFix``, which
    /// changes once, and the position only on the tap, so the sheet is not
    /// rebuilt on every fix.
    ///
    /// **The stop it puts down is not called "My Location".** It stays where
    /// the hiker stood, and the draft is kept across launches, so tomorrow the
    /// name would be wrong. It goes down unnamed for ``TrailStopNamer``, and is
    /// never kept as a recent.
    private var myLocationRow: some View {
        let hasFix = locationManager?.hasFix == true
        // A refusal is the one state no fix is coming from.
        let isDenied = locationManager?.isAccessDenied == true
        let status = if hasFix {
            ""
        } else if isDenied {
            String(localized: "Location access is off")
        } else {
            String(localized: "Waiting for your location")
        }
        return Button {
            guard let here = locationManager?.coordinate else { return }
            onPick(TrailStopSearchPick(name: "", coordinate: here))
        } label: {
            PlaceSearchRow(
                systemImage: "location.circle.fill",
                title: String(localized: "My Location"),
                subtitle: status,
                glyphStyle: hasFix ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary),
                titleStyle: hasFix ? .primary : .secondary
            )
        }
        .buttonStyle(.plain)
        .disabled(!hasFix)
        // Not a recent, so a swipe cannot take it away.
        .deleteDisabled(true)
        .accessibilityIdentifier("trail-stop-search-here")
    }

    private func row(for recent: TrailStopRecent) -> some View {
        PlaceSearchRow(systemImage: "clock.fill", title: recent.name, subtitle: recent.subtitle)
    }
}
