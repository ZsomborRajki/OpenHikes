//
//  SheetPresentation+FinishedWalk.swift
//  OpenHikes
//
//  Where the summary of a walk that finished its trail by itself may open.
//

import Foundation
import OpenHikesData
import SwiftData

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

extension HikeWalk {
    /// An ending can outlive its row. An automatic finish then has nothing
    /// to open, while an explicit End can still open the hike.
    static func kept(id walkID: UUID, along hikeID: UUID, in context: ModelContext) -> HikeWalk? {
        let descriptor = FetchDescriptor<HikeWalk>(predicate: #Predicate { $0.id == walkID && $0.hikeID == hikeID })
        return try? context.fetch(descriptor).first
    }
}
