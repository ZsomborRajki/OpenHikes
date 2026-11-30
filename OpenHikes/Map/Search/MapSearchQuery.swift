//
//  MapSearchQuery.swift
//  OpenHikes
//
//  Reads what is typed in the sheet's search field, so that `MapSheet` reads
//  it nowhere (#1795).
//
//  The hikes list ranks by the query and draws the *Search Maps for "…"* row
//  from it, so it needs every character. Read in `MapSheet`'s body and passed
//  down as an argument, the text made each keystroke an input of the sheet,
//  and re-ran its `NavigationStack` with everything attached to it. Read here,
//  the keystroke re-runs this body and the list's, and the sheet is left alone.
//
//  The content is a closure, so it is evaluated in this body rather than the
//  one that writes it: that is the whole point of the type.
//

import SwiftUI

struct MapSearchQuery<Content: View>: View {
    /// Where the text lives. See ``SheetPresentation/searchText``.
    var presentation: SheetPresentation
    @ViewBuilder var content: (String) -> Content

    var body: some View {
        content(presentation.searchText)
    }
}
