//
//  MapSearchField.swift
//  OpenHikes
//
//  The sheet's search field, as a `View` of its own so that typing in it
//  re-runs this body and nothing above it (#1795).
//
//  It was a computed property on `MapSheet`, and a computed property is
//  inlined into the body that declares it (*Render isolation, in practice* in
//  `AGENTS.md`). The field reads the query three times — its `onChange`, its
//  `.task(id:)` and whether to show the clear button — so every character
//  typed re-ran the whole sheet: the `NavigationStack` and its path binding,
//  the GPX importer, two sheets, three `onChange`s and
//  ``PushedScreenReport``. Here the reads belong to this body alone, and
//  ``MapSearchQuery`` carries the same text to the hikes list.
//
//  Focus stays with the sheet, which hands it down as a binding: it changes
//  once per search, not once per character, and the sheet is what reacts to
//  it by raising itself to full height. The search request a Return starts,
//  and the task it is held in, stay the sheet's too, so the clear button hands
//  the clearing back up through ``onClear``.
//

import SwiftUI

struct MapSearchField: View {
    /// Where the text lives. See ``SheetPresentation/searchText``.
    var presentation: SheetPresentation
    var completer: SearchCompleter
    var community: CommunityBrowser
    var isFocused: FocusState<Bool>.Binding
    /// Return pressed with no suggestion chosen.
    var onSubmit: () -> Void
    /// The clear button, which empties the field and stops a search in flight.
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
                    // The same fragment, asked of the community. Gated by its
                    // own trimming rather than the completer's policy: the two
                    // answer different questions and a place suggestion the
                    // hiker has already committed to is still a trail name
                    // worth looking up.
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
        // A capsule rather than a 12pt rounded rectangle: a search field is a
        // capsule everywhere in iOS 26, and it is what lets the circular
        // settings button beside it read as the same family of control.
        .glassSurface(.regular, in: .capsule)
    }
}
