//
//  TravelTimeBubbleView.swift
//  OpenHikes
//
//  A time in a capsule, standing on a line: the trail maker's route times, and
//  the time left on a walk. One look for both; what a bubble says and how it
//  gives way to its neighbors are each owner's own.
//

import MapKit
#if canImport(UIKit)
import UIKit
#endif

#if os(iOS)
class TravelTimeBubbleView: MKAnnotationView {
    private static let padding = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
    private static let shadowOpacity: Float = 0.2

    private let label = UILabel()

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        collisionMode = .rectangle
        label.font = .preferredFont(forTextStyle: .caption1).bold
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        addSubview(label)
        layer.shadowColor = CGColor(gray: 0, alpha: 1)
        layer.shadowOpacity = Self.shadowOpacity
        layer.shadowRadius = 2
        layer.shadowOffset = .zero
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("A travel time bubble is created in code only")
    }

    /// Draws `time` in the page's own color on `fill`, or in the label color on the
    /// system background when there is no fill. Both stay dynamic, so they turn over
    /// with the map's appearance.
    func showTime(_ time: String?, fill: UIColor?) {
        label.text = time
        label.textColor = fill == nil ? .label : .systemBackground
        backgroundColor = fill ?? .systemBackground
        let size = label.intrinsicContentSize
        bounds = CGRect(
            x: 0,
            y: 0,
            width: size.width + Self.padding.left + Self.padding.right,
            height: size.height + Self.padding.top + Self.padding.bottom
        )
        label.frame = bounds.inset(by: Self.padding)
        layer.cornerRadius = bounds.height / 2
    }
}

private extension UIFont {
    var bold: UIFont {
        fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? self
    }
}
#endif
