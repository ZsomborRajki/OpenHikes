//
//  MapControlModals+QuickAction.swift
//  OpenHikes
//
//  What the Home Screen's *Record a Hike* does with whatever was open when
//  the app was left: the recording's screen is a push under all of it.
//

extension MapControlModals {
    /// *Stop* and *End* ask over a place card too, and closing the card puts
    /// their question away unanswered. So nothing is done under one of those.
    func recordFromHomeScreen(model: OpenHikesModel) {
        let stop = model.recordingStop
        let isEnding = model.walkEnd.isAsking || stop.isAskingName || stop.isConfirmingDiscard
        guard !isEnding || !covers.isAlertInFront else { return }
        Task {
            let isAlertUp = await covers.close()
            model.recordingEntry.requestFromHomeScreen(underAlert: isAlertUp || model.walkEnd.isAsking)
        }
    }
}
