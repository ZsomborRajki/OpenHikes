//
//  HikeImportBatch.swift
//  OpenHikes
//
//  The files of one act of the hiker's, picked together or opened alone, and
//  which of their hikes the map is left on.
//

import Foundation
import OpenHikesData
import SwiftUI

/// Imports files one after another, then shows the last hike they became. When
/// the hiker has moved on since the first was begun, the hikes stay in the
/// library and only the map is left alone.
///
/// One token for all of them and one selection after the last, because
/// ``ImportSelectionGate`` takes any change of the selection for the hiker's: it
/// would refuse the map to the file after one that was shown.
struct HikeImportBatch {
    let sheet: SheetPresentation
    let selectedHike: Binding<Hike?>
    let gate: () -> ImportSelectionGate
    let currentRecordingHikeID: () -> UUID?
    let importFile: (URL) async -> HikeImportOutcome

    /// What became of each file, in the order of `urls`.
    func run(_ urls: [URL]) async -> [HikeImportOutcome] {
        let token = gate().token(selectedHikeID: selectedHike.wrappedValue?.id, path: sheet.path)
        var outcomes: [HikeImportOutcome] = []
        for url in urls { outcomes.append(await importFile(url)) }

        guard let hike = outcomes.compactMap(\.hike).last,
              gate().permits(
                  token: token,
                  selectedHikeID: selectedHike.wrappedValue?.id,
                  path: sheet.path,
                  currentRecordingHikeID: currentRecordingHikeID(),
                  recordingPresented: sheet.isRecordingPresented
              ) else { return outcomes }
        selectedHike.wrappedValue = hike
        // The selection draws the imported route; expanding reveals it.
        sheet.makeRoomForTheMap()
        return outcomes
    }
}
