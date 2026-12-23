//
//  MapPhotoControls.swift
//  OpenHikes
//
//  The camera pill on the map's leading edge: take a photo of the trail, add
//  one from the library and, where the screen has somewhere to put it, add a
//  place.
//
//  UIKit, because it has to stay level with the location button while the sheet
//  is dragged. ``MapView/Coordinator/applySheetTop(on:)`` moves both by a
//  constraint constant, with no SwiftUI pass between.
//
//  *Add Place* is on top, because the pill is pinned at its foot: the other two
//  stay put whether it is offered or not.
//

import Foundation

#if os(iOS)
import OpenHikesData
import UIKit

final class MapPhotoControlsView: UIView {
    private let onCamera: () -> Void
    private let onLibrary: () -> Void
    private let onAddPlace: () -> Void
    /// Hidden while the screen offering the pill has nowhere to put a place,
    /// which takes it out of the stack.
    private(set) var addPlaceButton: UIView?

    init(
        onCamera: @escaping () -> Void,
        onLibrary: @escaping () -> Void,
        onAddPlace: @escaping () -> Void = { /* no-op default */ }
    ) {
        self.onCamera = onCamera
        self.onLibrary = onLibrary
        self.onAddPlace = onAddPlace
        super.init(frame: .zero)
        buildHierarchy()
    }

    /// The map is told to lay out as well. Nothing else marks it as needing a
    /// pass, and until one the third button stands above the pill's two-button
    /// frame, drawn where no tap reaches it.
    func setAddPlaceVisible(_ visible: Bool) {
        guard let addPlaceButton, addPlaceButton.isHidden == visible else { return }
        addPlaceButton.isHidden = !visible
        superview?.setNeedsLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MapPhotoControlsView is created in code only")
    }

    private func buildHierarchy() {
        let addPlace = MapGlassPill.button(
            symbol: "mappin.and.ellipse",
            label: String(localized: "Add a place to this trail"),
            identifier: "map-add-place-button",
            action: onAddPlace
        ).glass
        addPlace.isHidden = true
        addPlaceButton = addPlace

        MapGlassPill.install(
            [
                addPlace,
                MapGlassPill.button(
                    symbol: "camera.fill",
                    label: String(localized: "Take a photo of this trail"),
                    identifier: "map-camera-button",
                    action: onCamera
                ).glass,
                MapGlassPill.button(
                    symbol: "photo.on.rectangle.angled",
                    label: String(localized: "Add a photo from your library"),
                    identifier: "map-photo-library-button",
                    action: onLibrary
                ).glass,
            ],
            in: self
        )
    }
}
#endif

extension MapView.Coordinator {
    /// Shows or hides the pill imperatively, so that navigating between screens
    /// never re-renders the map.
    func observePhotoControls(_ controller: PhotoCaptureController) {
        photoCaptureController = controller
        applyPhotoControlsVisibility(animated: false)
        reobserving(self, controller) {
            _ = controller.isAvailable
            _ = controller.canAddPlace
        } onChange: { coordinator, model in
            coordinator.applyPhotoControlsVisibility(animated: true)
            coordinator.observePhotoControls(model)
        }
    }

    private func applyPhotoControlsVisibility(animated: Bool) {
        #if os(iOS)
        guard let photoControls else { return }
        let visible = photoCaptureController?.isAvailable == true
        // Only while the pill is showing: one on its way out keeps the buttons
        // it had, rather than shrinking as it fades.
        if visible {
            photoControls.setAddPlaceVisible(photoCaptureController?.canAddPlace == true)
        }
        // The junction warnings button stands on whichever pill is up.
        applyJunctionButtonPlacement()
        photoControls.fadeMapControl(
            visible: visible,
            restingAlpha: sheetAlpha,
            animated: animated
        ) { [weak self] in
            guard let self else { return false }
            return photoCaptureController?.isAvailable != true
        }
        #endif
    }
}
