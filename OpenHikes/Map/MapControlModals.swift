//
//  MapControlModals.swift
//  OpenHikes
//
//  What the map's own controls open, and which sheet puts each of them up: the
//  map sheet's contents (``MapScreenAlerts`` says why), or a place card while
//  one is up.
//
//  A place card leaves the map live behind it, its controls included, and the
//  map sheet's contents are already presenting the card. Measured: a sheet
//  asked for from under the card waits, and comes up when the card is closed,
//  over a map the hiker has moved on from. An alert comes up at once, and
//  takes the card down with it. So a card says when it is up, and presents
//  them over itself.
//
//  The question off the trail (``OffTrailQuestion``) is here because a fix can
//  raise it while a card is up. A Stop's (``RecordingStopQuestion``) and an
//  End's (``WalkEndQuestion``) are here because the capsule on the map asks
//  them as well as a screen's bar.
//
//  *Offline Maps* goes the other way: it is pushed onto the map sheet, and a
//  push under a card lands behind it. So the card closes first.
//

import SwiftUI

/// What the map's own controls open, and which sheet puts each up.
///
/// A reference type the root view holds and both sides reach: the map raises
/// the flags, and each is read by the modifier that presents it, in its own
/// body. The root view hands this on and reads none of them, or raising one
/// would run the whole map screen's body again.
@Observable
final class MapControlModals {
    /// A sheet that can present what a map control opens.
    enum Presenter {
        /// The map sheet's contents, where nothing else is over the map.
        case mapSheet
        /// A place card that leaves the map live behind it.
        case card
    }

    /// *Map Modes*, from the pill's upper half.
    var showsMapModes = false
    /// Why the map cannot show where the hiker is, from the pill's lower half
    /// once location has been refused.
    var showsLocationAccess = false
    /// The forecast, from the weather badge.
    var showsWeatherDetail = false
    /// What closes all of them, and anything else over the map sheet.
    let covers = MapSheetCovers()

    /// How many place cards are up over the map sheet: one or none.
    private(set) var cardsInFront = 0
    /// Whether the card is to close, for *Offline Maps* to open on the map
    /// sheet under it.
    private(set) var isClosingCard = false

    /// What *Map Modes*' *Offline Maps* row opens, handed over by the screen
    /// that holds the map sheet's path.
    @ObservationIgnored private var openOfflineMaps: (() -> Void)?
    /// Set by the row, and read once *Map Modes* has gone.
    @ObservationIgnored private var opensOfflineMapsOnDismiss = false

    func cardDidAppear() {
        cardsInFront += 1
    }

    /// Never below none, so a card that says it went twice cannot leave the
    /// next card uncounted, and the map sheet presenting from under it.
    func cardDidDisappear() {
        cardsInFront = max(0, cardsInFront - 1)
        guard isClosingCard, cardsInFront == 0 else { return }
        isClosingCard = false
        openAwaitedOfflineMaps()
    }

    func onOpenOfflineMaps(_ open: @escaping () -> Void) {
        openOfflineMaps = open
    }

    /// Closes *Map Modes* and, once it is down, opens *Offline Maps*: pushed
    /// while the sheet is still going, it would land behind it.
    func dismissMapModesOpeningOfflineMaps() {
        opensOfflineMapsOnDismiss = true
        showsMapModes = false
    }

    /// *Map Modes* has gone, from whichever presenter put it up. Its row's
    /// *Offline Maps* waits for a card in front to go too.
    func mapModesDidDismiss() {
        guard opensOfflineMapsOnDismiss else { return }
        if cardsInFront > 0 {
            isClosingCard = true
        } else {
            openAwaitedOfflineMaps()
        }
    }

    private func openAwaitedOfflineMaps() {
        opensOfflineMapsOnDismiss = false
        openOfflineMaps?()
    }

    /// Whether `presenter` is the one to put up what a map control opens:
    /// the card while there is one, and the map sheet otherwise.
    func isPresenter(_ presenter: Presenter) -> Bool {
        switch presenter {
        case .mapSheet: cardsInFront == 0
        case .card: true
        }
    }

    /// Drives one of them from `presenter`: up while it is raised and
    /// `presenter` is the one to put it up. Closing it, from either, lowers
    /// the one flag.
    ///
    /// Building it reads the flag and the counter — `Binding(get:set:)`
    /// calls its getter as it is made — so the modifier that builds it in its
    /// body is their reader, and nothing above it. See *Render isolation, in
    /// practice* in the repository instructions.
    func binding(_ isRaised: Binding<Bool>, for presenter: Presenter) -> Binding<Bool> {
        Binding(
            get: { isRaised.wrappedValue && self.isPresenter(presenter) },
            set: { if !$0 { isRaised.wrappedValue = false } }
        )
    }
}

extension View {
    /// Attaches what the map's controls open to the view it can be presented
    /// from — the map sheet's contents — and hands it to the place cards
    /// presented from inside them.
    func mapControlModals(_ modals: MapControlModals, model: OpenHikesModel) -> some View {
        presentingMapControls(modals, from: .mapSheet, model: model)
            .mapSheetCovers(modals.covers)
            .environment(modals)
    }

    /// For a place card that leaves the map live behind it: presents what
    /// the map's controls open over the card while the card is up — see
    /// ``MapControlModals``.
    func presentsMapControlsOverCard() -> some View {
        modifier(MapControlsOverCard())
    }
}

private extension View {
    /// What the map's controls open, attached to `presenter`, with the walk's
    /// off-trail question, the questions a Stop and an End ask, and the Home
    /// Screen quick action's.
    func presentingMapControls(
        _ modals: MapControlModals,
        from presenter: MapControlModals.Presenter,
        model: OpenHikesModel
    ) -> some View {
        weatherDetailSheet(modals, from: presenter, weather: model.weatherManager)
            .mapModesSheet(
                modals,
                from: presenter,
                settings: model.storedSettings,
                locationManager: model.locationManager,
                offlineCountries: model.offlineCountries
            )
            .locationAccessAlert(modals, from: presenter)
            .offTrailQuestionAlert(modals, from: presenter, model: model)
            .recordingStopAlerts(modals, from: presenter, question: model.recordingStop)
            .walkEndAlerts(modals, from: presenter, question: model.walkEnd)
            .quickActionWalkAlert(modals, from: presenter, model: model)
    }
}

/// Reads the modals and the model from the environment, so a card is handed
/// neither. Both are absent in a preview, which then presents nothing.
private struct MapControlsOverCard: ViewModifier {
    @Environment(MapControlModals.self) private var modals: MapControlModals?
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    func body(content: Content) -> some View {
        if let modals, let appModel {
            content
                .onAppear(perform: modals.cardDidAppear)
                .onDisappear(perform: modals.cardDidDisappear)
                .presentingMapControls(modals, from: .card, model: appModel)
                .dismiss(when: modals.isClosingCard)
        } else {
            content
        }
    }
}
