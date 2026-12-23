//
//  OfflineCountriesBar.swift
//  OpenHikes
//
//  What stands over *Offline Maps*' list and does not scroll with it: the field
//  that searches the areas by name, and the order the list is in.
//
//  The order steps aside while the field has the keyboard or holds a query,
//  because a search lists what answers it best first, whatever the order.
//

import OpenHikesShared
import SwiftUI

struct OfflineCountriesBar: View {
    @Binding var query: String
    var isSearchFocused: FocusState<Bool>.Binding
    /// The order the list is in, and the ones to offer.
    let sort: OfflineCountrySort
    /// The order the hiker picked, which the haptic answers rather than
    /// ``sort``: the list turns nearest first by itself as the position is
    /// read.
    let chosenSort: OfflineCountrySort?
    let orders: [OfflineCountrySort]
    let onSort: (OfflineCountrySort) -> Void

    private static let spacing: CGFloat = 10
    private static let fieldPadding: CGFloat = 10

    var body: some View {
        let isSearching = isSearchFocused.wrappedValue || !query.isEmpty
        GlassStack {
            HStack(spacing: Self.spacing) {
                searchField
                if !isSearching { sortMenu }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .animation(.snappy, value: isSearching)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search", text: $query)
                .accessibilityIdentifier("offline-maps-search")
                .focused(isSearchFocused)
                .autocorrectionDisabled()
                .submitLabel(.search)
                #if os(iOS)
                .textInputAutocapitalization(.words)
                #endif
            if !query.isEmpty {
                ClearFieldButton(identifier: "offline-maps-clear-search") { query = "" }
            }
        }
        .padding(Self.fieldPadding)
        .glassSurface(.regular, in: .capsule)
    }

    private var sortMenu: some View {
        SortMenu(
            options: orders.map { SortMenuOption(value: $0, title: $0.title, symbol: $0.symbol) },
            selection: Binding(
                get: { sort },
                set: { chosen in
                    if let chosen { onSort(chosen) }
                }
            ),
            title: sort.title,
            label: "Sort offline maps",
            identifier: "offline-maps-order-button"
        )
        // See `SortMenu+Equatable.swift`.
        .equatable()
        .sensoryFeedback(HapticMoment.choiceChanged.feedback, trigger: chosenSort)
        .transition(.opacity)
    }
}
