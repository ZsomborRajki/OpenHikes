//
//  RecordingView.swift
//  OpenHikes
//

import CoreLocation
import Foundation
import OpenHikesData
import SwiftUI

struct RecordingView: View {
    let recorder: HikeRecorder
    /// What the bar's idle Start goes through, so that it asks before ending a
    /// walk as the map's record button does: see ``RecordingEntry``.
    let entry: RecordingEntry
    /// What the bar's Stop asks, which the map's capsule asks too.
    let stopQuestion: RecordingStopQuestion
    var mapController: MapController
    /// Whether the map is to follow the hiker as the screen appears: see
    /// ``SheetPresentation/claimsFirstFraming(of:)``.
    let claimsFirstFraming: () -> Bool
    /// Offers the map's camera pill while a walk is being recorded. `nil` in a
    /// preview.
    var photoCapture: PhotoCaptureController?
    /// Draws the photos already taken on this walk as pins on the live track.
    var photoPins: PhotoMapPinController?
    /// Opens the gallery when one of those pins is tapped. Carries the draft
    /// with it, because the recorder's hike is this screen's to know.
    var onOpenPhoto: (Hike, HikePhoto) -> Void = { _, _ in /* no-op default */ }
    /// Draws the places added on this walk.
    var placePins: TrailPlacePinController?
    /// Where the camera pill's *Add Place* asks OpenStreetMap what is here, or
    /// `nil` for a launch that must not ask.
    var placeSource: (any TrailPointSourcing)?
    /// Pushes one of the walk's places, where its photographs are taken.
    var onOpenPlace: (Hike, UUID) -> Void = { _, _ in /* no-op default */ }
    /// Pushes ``HikePlaceAdder`` for a place of the hiker's own at where they
    /// stood.
    var onAddOwnPlace: (Hike, CLLocationCoordinate2D) -> Void = { _, _ in /* no-op default */ }
    /// Pushes ``HikePlacesNearbyView`` for the walk.
    var onFindPlacesNearby: (Hike) -> Void = { _ in /* no-op default */ }

    private var recordingFailure: RecordingFailure? {
        if case let .failed(failure) = recorder.phase {
            failure
        } else {
            nil
        }
    }

    private var showingFailure: Binding<Bool> {
        Binding(
            get: {
                recordingFailure != nil && !recorder.canRetrySave
            },
            set: { if !$0 { recorder.dismissFailure() } }
        )
    }

    private var failureNeedsSettings: Bool {
        recordingFailure == .locationDenied
            || recordingFailure == .preciseLocationRequired
    }

    var body: some View {
        ScrollView {
            RecordingPlaceTips(recorder: recorder)
            RecordingCard(recorder: recorder, question: stopQuestion)
                .padding()
            // The places added so far on this walk, each opening its own
            // screen.
            if let hike = recorder.currentHike {
                HikePlaceSection(hike: hike, mapPins: placePins, onOpen: { placeID in
                    onOpenPlace(hike, placeID)
                })
                .padding(.horizontal)
                .background {
                    HikePlacePinClaim(hike: hike, controller: placePins) { placeID in
                        onOpenPlace(hike, placeID)
                    }
                }
            }
        }
        // What the side panel stands as tall as: see ``SidePanelFit``.
        .fitsSidePanel()
        .navigationTitle("Record Hike")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .softScrollEdgeEffect(for: .top)
        .toolbar {
            RecordingBar(recorder: recorder, entry: entry, question: stopQuestion)
        }
        // *Places Nearby* only where the map can ask OpenStreetMap, which a
        // test launch cannot.
        .recordingAddPlace(
            recorder: recorder,
            photoCapture: photoCapture,
            source: placeSource,
            onAdded: onOpenPlace,
            onAddOwn: onAddOwnPlace,
            onFindNearby: placePins?.around.finder.isAvailable == true ? onFindPlacesNearby : nil
        )
        .onAppear {
            if claimsFirstFraming() { mapController.followUser() }
        }
        // `isActive` and not `isCapturingFixes`, because a hiker who paused to
        // work out where they are is the one asking for the screen to stay on.
        .keepsScreenAwake { recorder.isActive && !recorder.isJournalUnreadable }
        // A background because the claim is all this draws: see
        // ``HikePhotoPinClaim`` for why it is a view of its own.
        .background {
            if let hike = recorder.currentHike {
                HikePhotoPinClaim(hike: hike, controller: photoPins) { photo in
                    onOpenPhoto(hike, photo)
                }
            }
        }
        // The phase is a coloured dot and a word in the bar, so nobody hears
        // it change.
        .onChange(of: recorder.phase) { _, phase in
            AccessibilityNotification.Announcement(phase.accessibilityTitle)
                .post()
        }
        .failureAlert(isPresented: showingFailure, error: recordingFailure) {
            if failureNeedsSettings {
                OpenSettingsLink.link
            }
            Button("OK", role: .cancel) { /* no-op */ }
        }
    }
}
