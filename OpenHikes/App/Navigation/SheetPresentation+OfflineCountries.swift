//
//  SheetPresentation+OfflineCountries.swift
//  OpenHikes
//
//  *Offline Maps* over whatever the sheet shows, from *Map Modes*, and the
//  whole sheet for its search field.
//

import SwiftUI

extension SheetPresentation {
    /// Pushes *Offline Maps*, or comes back to it where it is already open.
    func showOfflineCountries() {
        show(.offlineCountries)
    }

    /// Raises the sheet to its full height for the list's search field: at the
    /// middle the keyboard would cover what the search finds.
    func makeRoomToSearch() {
        guard detent != .large else { return }
        withAnimation { detent = .large }
    }
}
