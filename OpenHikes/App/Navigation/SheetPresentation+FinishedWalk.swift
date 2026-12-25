//
//  SheetPresentation+FinishedWalk.swift
//  OpenHikes
//
//  Where the summary of a walk that finished its trail by itself may open.
//

import Foundation

extension SheetPresentation {
    /// Whether the summary may open: over the library or over the trail's own
    /// screen, with nothing presented over either. Opening it replaces the
    /// path, which would take a hiker out of the maker for an end nobody asked
    /// for. The walk is in *History* either way.
    func hasRoomForFinishedWalk(along hikeID: UUID, under covers: MapSheetCovers, browsingCommunity: Bool) -> Bool {
        guard !photoGallery.isOpen, !covers.isUp else { return false }
        if hasPushedScreen { return presentedHikeID == hikeID }
        // Opening a hike from the root clears the search field.
        return !browsingCommunity && searchText.isEmpty
    }
}
