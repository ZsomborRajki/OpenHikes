//
//  MapTrailPointSearchControl.swift
//  OpenHikes
//
//  *Search this area*, in the trail maker: a second ``MapAreaSearchView``, with
//  its own callback, caption and rule for when it is on screen.
//
//  **This pill and the Community tab's are never up together.** They stand in
//  one strip, and a tab selection survives a push, so both would be offered to
//  a hiker who went from the Community tab to the maker.
//  ``MapView/Coordinator/withdrawAreaSearchForDrawing(_:)`` withdraws the other
//  one.
//
//  Offered whenever the maker is up, before there is a line too, and after a
//  failure, because the answer to a busy server is to tap again. Above
//  ``TrailPointQuery/maximumRadiusMeters`` it is dimmed and not withdrawn.
//

import Foundation
import MapKit

#if os(iOS)
extension MapView {
    /// The maker's *Search this area*, in the strip the Community tab's sits
    /// in.
    ///
    /// The tap tells the finder what is on screen before it asks: the map above
    /// the sheet, or above its middle detent when the lowered sheet's map is
    /// past the places' ceiling. See `MapCoordinator+AreaSearchRegion.swift`.
    func addTrailPointSearchControl(
        to mapView: MKMapView,
        _ coordinator: Coordinator,
        alignedTo guide: UILayoutGuide
    ) {
        let control = MapAreaSearchView(
            identifiers: .trailPoints,
            onTap: { [trailMaker, weak coordinator, weak mapView] in
                if let coordinator, let mapView {
                    trailMaker.finder.regionDidSettle(
                        coordinator.areaSearchRegionForTap(of: mapView, within: TrailPointFinder.isWithinCeiling)
                    )
                }
                trailMaker.searchNearbyPlaces()
            },
            onDismissNotice: { [trailMaker] in trailMaker.finder.dismissNotice() }
        )
        // The maker is not up on launch, so the pill starts hidden.
        placeInAreaSearchStrip(control, on: mapView, alignedTo: guide)
        coordinator.trailPointSearchControl = control
    }
}
#endif

extension MapView.Coordinator {
    /// Shows, hides, dims, spins or captions the pill as the maker and its
    /// finder change. Only a re-registration is `animated`: the first pass
    /// arranges a control nobody has seen.
    func observeTrailPointSearch(_ controller: TrailDraftController, animated: Bool = false) {
        applyTrailPointSearchVisibility(animated: animated)
        reobserving(self, controller) {
            _ = controller.isEditing
            _ = controller.finder.isSearching
            // The photographs are the same tap's other question, so their
            // search spins the same pill.
            _ = controller.photos.isSearching
            _ = controller.finder.searchableArea
            _ = controller.finder.notice
            _ = controller.finder.filter.hidden
            _ = controller.finder.filter.photosShown
            _ = controller.finder.filter.placesShown
        } onChange: { coordinator, model in
            coordinator.observeTrailPointSearch(model, animated: true)
        }
    }

    /// Shows the maker's pill or takes it away. Withdrawn while a callout is
    /// open, because MapKit draws a callout above its pin, where the pill would
    /// cover it: see ``withdrawAreaSearchForCallout(open:)``.
    func applyTrailPointSearchVisibility(animated: Bool) {
        #if os(iOS)
        guard let trailPointSearchControl, let controller = trailDraftController else { return }
        let finder = controller.finder
        // Withheld on a launch with no source, and while the places are
        // switched off: a search would add pins nobody can see.
        let visible = controller.isEditing && finder.isAvailable && finder.filter.placesShown
            && !hasOpenCallout
        trailPointSearchControl.isSearching = controller.isSearchingArea
        // Busy and out of range share one `isEnabled`, and the spinner tells
        // them apart.
        trailPointSearchControl.isEnabled = controller.canSearchArea
        // Cleared with the pill, so a caption never outlives it.
        trailPointSearchControl.notice = visible ? finder.notice?.caption : nil
        // Read again when a fade-out lands, because the switch withdraws the
        // pill with the maker still up.
        trailPointSearchControl.fadeMapControl(visible: visible, restingAlpha: 1, animated: animated) { [weak self] in
            guard let self else { return false }
            return trailDraftController.map { $0.isEditing && $0.finder.filter.placesShown } != true
        }
        #endif
    }
}
