//
//  MapLayoutObserver.swift
//  OpenHikes
//
//  How the row along the map's bottom hears that the map changed size. The row
//  is placed by a constant measured from the map's own height, and a window can
//  change size and keep the side panel, as an iPad's does when it turns. No
//  input of ``MapView`` changes then, so `update(_:_:)` never runs, and the row
//  would stay where the old height had put it.
//
//  So the map says so itself. `MKMapView` is not meant to be subclassed, and
//  its delegate hears nothing of the bounds, but a subview pinned to the map's
//  height is laid out exactly when that height changes.
//

#if os(iOS)
import MapKit
import UIKit

/// Draws nothing, takes no touch, and reports each time the map it is pinned
/// to changes height or safe area.
final class MapLayoutObserver: UIView {
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MapLayoutObserver is created in code only")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onChange()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        onChange()
    }
}

extension MapView {
    /// Has the map's bottom row follow the map's own size. No width, so there is
    /// nothing of it to draw or to touch.
    func addLayoutObserver(to mapView: MKMapView, _ coordinator: Coordinator) {
        // Weak, so neither the map's subviews nor its delegate closes a loop.
        let observer = MapLayoutObserver { [weak coordinator, weak mapView] in
            guard let coordinator, let mapView else { return }
            coordinator.applySheetTopIfGeometryChanged(on: mapView)
        }
        observer.translatesAutoresizingMaskIntoConstraints = false
        mapView.addSubview(observer)
        NSLayoutConstraint.activate([
            observer.leadingAnchor.constraint(equalTo: mapView.leadingAnchor),
            observer.topAnchor.constraint(equalTo: mapView.topAnchor),
            observer.bottomAnchor.constraint(equalTo: mapView.bottomAnchor),
            observer.widthAnchor.constraint(equalToConstant: 0),
        ])
    }
}
#endif
