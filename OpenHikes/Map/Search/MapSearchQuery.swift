//
//  MapSearchQuery.swift
//  OpenHikes
//
//  Reads what is typed in the sheet's search field, so that `MapSheet` reads it
//  nowhere and a keystroke re-runs only this body and the hikes list's. The
//  content is a closure for that reason: it is evaluated in this body and not
//  in the one that writes it.
//

import SwiftUI

struct MapSearchQuery<Content: View>: View {
    /// Where the text lives: see ``SheetPresentation/searchText``.
    var presentation: SheetPresentation
    @ViewBuilder var content: (String) -> Content

    var body: some View {
        content(presentation.searchText)
    }
}
