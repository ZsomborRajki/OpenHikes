//
//  MapScreenAlerts.swift
//  OpenHikes
//
//  Every alert the map screen raises, attached to the sheet's *contents*.
//  `OpenHikesView` is always presenting the sheet, so an alert attached beside
//  it either never appears or takes the sheet down for good.
//  `MapScreenAlertUITests` checks them.
//
//  What an alert reads is on `OpenHikesView` or the app model, so a rebuild of
//  the sheet does not lose it. The alerts a place card has to present over
//  itself are in ``MapControlModals``.
//

import SwiftUI

extension View {
    /// Attaches the map screen's alerts to the view they can actually be
    /// presented from.
    ///
    /// - Parameters:
    ///   - importReport: A picked file that couldn't become a kept hike, or
    ///     became one without every place — see ``HikeImportReport``.
    ///   - searchFailure: A search that couldn't be answered.
    ///   - startupIssue: Whether this launch is on temporary storage.
    ///   - photoCapture: The camera and library pickers' own failures.
    ///   - refusals: What the store turned down — see ``MapScreenRefusals``.
    func mapScreenAlerts(
        importReport: Binding<HikeImportReport>,
        searchFailure: Binding<SearchFailure?>,
        startupIssue: Binding<Bool>,
        photoCapture: Binding<PhotoCaptureState>,
        refusals: MapScreenRefusals
    ) -> some View {
        modifier(
            MapScreenAlerts(
                importReport: importReport,
                searchFailure: searchFailure,
                startupIssue: startupIssue,
                photoCapture: photoCapture,
                walkEndRefused: refusals.walkEnd,
                hikeDeletionRefused: refusals.hikeDeletion
            )
        )
    }
}

/// Something the hiker asked for on the map screen that the store refused and
/// put back, so that nothing changed.
struct MapScreenRefusals {
    /// The record button's End Hike and Record: see
    /// ``RecordingEntry/walkEndRefused``.
    let walkEnd: Binding<Bool>
    /// The hikes list's *Delete*: see ``HikeDeletion/Outcome/refused``.
    let hikeDeletion: Binding<Bool>
}

private struct MapScreenAlerts: ViewModifier {
    @Binding var importReport: HikeImportReport
    @Binding var searchFailure: SearchFailure?
    @Binding var startupIssue: Bool
    @Binding var photoCapture: PhotoCaptureState
    @Binding var walkEndRefused: Bool
    @Binding var hikeDeletionRefused: Bool

    private var placeNoticeShown: Binding<Bool> {
        Binding(
            get: { importReport.placeNotice != nil && importReport.failure == nil },
            set: { if !$0 { importReport.placeNotice = nil } }
        )
    }

    func body(content: Content) -> some View {
        content
            .failureAlert(isPresented: $importReport.failure.isPresent(), error: importReport.failure) {
                Button("OK", role: .cancel) { /* dismiss */ }
            }
            // Behind the failure, which one pick of several files can raise
            // beside it, so it is presented once that one is dismissed. See
            // ``HikeImportReport``.
            .alert(
                "Not Every Place Was Imported",
                isPresented: placeNoticeShown,
                presenting: importReport.placeNotice
            ) { _ in
                Button("OK", role: .cancel) { /* dismiss */ }
            } message: { notice in
                Text(notice.message)
            }
            // A silent search is indistinguishable from a broken one.
            .failureAlert(isPresented: $searchFailure.isPresent(), error: searchFailure) {
                Button("OK", role: .cancel) { /* dismiss */ }
            }
            .alert("Saved Hikes Unavailable", isPresented: $startupIssue) {
                Button("OK", role: .cancel) { /* dismiss */ }
            } message: {
                Text(
                    """
                        OpenHikes couldn’t open its saved hikes. This launch is using temporary storage, so \
                        changes won’t survive a relaunch, except the track of a hike you record. \
                        Existing data was left untouched.
                        """
                )
            }
            .photoCaptureAlerts($photoCapture)
            // In the words the detail's End uses: see ``WalkControls``.
            .alert("Could not end this hike", isPresented: $walkEndRefused) {
                Button("OK", role: .cancel) { /* dismiss */ }
            } message: {
                Text("Its record could not be saved, so the hike is still under way. Try ending it again.")
            }
            // In the words a refused place removal uses: see
            // ``HikePlaceRefusal``. A refusal is what a full disk does.
            .alert("Couldn’t Delete Hike", isPresented: $hikeDeletionRefused) {
                Button("OK", role: .cancel) { /* dismiss */ }
            } message: {
                Text("Check that the device has storage available, then try again.")
            }
    }
}
