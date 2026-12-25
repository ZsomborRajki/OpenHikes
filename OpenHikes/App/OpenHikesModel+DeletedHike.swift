//
//  OpenHikesModel+DeletedHike.swift
//  OpenHikes
//
//  Lets go of a hike whose row has left the store: one deleted here, and one
//  deleted on another device, which ``SelectedLineStoreWatch`` finds out.
//

import Foundation
import OpenHikesData
import SwiftUI

extension OpenHikesModel {
    /// What is done with a hike the store was found without.
    static func clearingWidgets(thenTelling feed: EventFeed<UUID>) -> (UUID) -> Void {
        { hikeID in
            HikeDeletion.clearWidgets(of: hikeID)
            feed.send(hikeID)
        }
    }

    /// Takes the hike off the map, the sheet and the watch, and forgets a walk
    /// along it. Nothing of it can be there any more, so every step answers for
    /// a hike it does not hold.
    ///
    /// The path is written last, once, and only where a screen goes with it: an
    /// equal one still updates the stack. See ``SheetPresentation/path``.
    ///
    /// - Parameter selectedHike: A binding, because an `inout` is written back
    ///   only as this returns, which is after the path. Letting go of it takes
    ///   the widget, auto-save and the id kept for the next launch along: see
    ///   ``selectedHikeDidChange(to:)``.
    func letGo(
        ofDeletedHike hikeID: UUID,
        selectedHike: Binding<Hike?>,
        sheet: SheetPresentation,
        highlight: RouteHighlight
    ) {
        var selection = selectedHike.wrappedValue
        var path = sheet.path
        if SheetRoute.removeHike(hikeID, selectedHike: &selection, from: &path) {
            selectedHike.wrappedValue = selection
            highlight.move(to: nil)
        }
        if path.count != sheet.path.count { sheet.path = path }
        // What is left of the walk once its row has gone: the session's memory
        // of it and the pin on the tracker.
        walkSession.discardWalk(forDeletedHike: hikeID)
        // After the walk's end, which this makes a late one. Not where the
        // widgets' files stay: see ``HikeDeletion``.
        if storageIsDurable { backgroundTracker.letGo(ofDeletedHike: hikeID) }
        watchLink?.removeFromWatch(hikeID)
    }
}
