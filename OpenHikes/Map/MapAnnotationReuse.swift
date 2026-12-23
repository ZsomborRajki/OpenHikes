//
//  MapAnnotationReuse.swift
//  OpenHikes
//
//  The first three lines of every annotation view this map draws.
//

import MapKit

extension MKMapView {
    /// A recycled `View` for `annotation`, or a new one, pointed at `annotation`
    /// either way: `dequeueReusableAnnotationView(withIdentifier:)` hands back a
    /// view still pointing at whatever it last drew.
    func reusableView<View: MKAnnotationView>(
        _: View.Type,
        for annotation: any MKAnnotation,
        reuseIdentifier: String
    ) -> View {
        let view = dequeueReusableAnnotationView(withIdentifier: reuseIdentifier) as? View
            ?? View(annotation: annotation, reuseIdentifier: reuseIdentifier)
        view.annotation = annotation
        return view
    }
}
