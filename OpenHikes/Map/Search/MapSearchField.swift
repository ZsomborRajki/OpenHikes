//
//  MapSearchField.swift
//  OpenHikes
//
//  The sheet's search field, a `View` of its own so that typing in it re-runs
//  this body and nothing above it (*Render isolation, in practice* in
//  `AGENTS.md`). ``MapSearchQuery`` carries the same text to the hikes list.
//
//  Focus stays with the sheet, which raises itself to full height by it and
//  hands it down as a binding: it changes once a search, not once a character.
//  The search a Return starts is the sheet's as well, which is why the clear
//  button hands the clearing up through ``onClear``.
//

import SwiftUI

struct MapSearchField: View {
    /// Where the text lives: see ``SheetPresentation/searchText``.
    var presentation: SheetPresentation
    var completer: SearchCompleter
    var community: CommunityBrowser
    var isFocused: FocusState<Bool>.Binding
    /// Return pressed with no suggestion chosen.
    var onSubmit: () -> Void
    /// Empties the field and stops a search in flight.
    var onClear: () -> Void

    var body: some View {
        let query = presentation.searchText
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Search Maps", text: presentation.searchTextBinding)
                .accessibilityIdentifier("map-search")
                .focused(isFocused)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit(onSubmit)
                .onChange(of: query) { _, value in
                    completer.update(query: value)
                    // Not gated by the completer's policy: the name of a place
                    // already chosen is still a trail name worth looking up.
                    community.prepareTitleSearch(matching: value)
                }
                .task(id: CommunityBrowser.normalizedTitle(query)) {
                    await community.searchAfterQuietPeriod(matching: presentation.searchText)
                }
                #if os(iOS)
                .textInputAutocapitalization(.words)
                #endif

            if !query.isEmpty {
                ClearFieldButton(identifier: "clear-search-button", action: onClear)
            }
        }
        .padding(10)
        .glassSurface(.regular, in: .capsule)
    }
}
