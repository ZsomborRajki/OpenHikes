//
//  CreditLineRoom.swift
//  OpenHikes
//
//  The row the map's credit line may fill, up to the tracking pill.
//

#if os(iOS)
import MapKit
import UIKit

/// Draws nothing and takes no touch. As wide as the credit line may be, and
/// where that is narrow it stops the line's text growing: at the largest sizes
/// the line would take so many rows there that the buttons standing on it, a
/// recording's Stop among them, would leave the map at its top.
final class CreditLineRoom: UIView {
    /// What *OpenStreetMap* needs to stay in one piece at the largest text size.
    private static let narrowestForEverySize: CGFloat = 280

    private weak var credit: UIView?

    init(for credit: UIView) {
        self.credit = credit
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CreditLineRoom is created in code only")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let largest: UIContentSizeCategory? = bounds.width < Self.narrowestForEverySize ? .extraExtraExtraLarge : nil
        guard let credit, credit.maximumContentSizeCategory != largest else { return }
        credit.maximumContentSizeCategory = largest
    }
}

extension MapView {
    /// The least gap between the credit line and the tracking pill. Small, because
    /// the longest credit leaves 3 points on a phone 320 points wide, and has to
    /// stay on one row there at the usual text size.
    static let creditLineTrailingGap: CGFloat = 2

    /// Keeps `credit` clear of `pill` and inside `guide`, which ends first where
    /// the pill stands beyond the safe area: see ``TrackingPillPlacement``.
    func addCreditLineRoom(
        for credit: UIView,
        to mapView: MKMapView,
        alignedTo guide: UILayoutGuide,
        beside pill: UIView
    ) {
        let room = CreditLineRoom(for: credit)
        room.translatesAutoresizingMaskIntoConstraints = false
        mapView.addSubview(room)
        let fills = room.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -Self.controlInset)
        fills.priority = .defaultHigh
        NSLayoutConstraint.activate([
            room.leadingAnchor.constraint(equalTo: credit.leadingAnchor),
            room.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -Self.controlInset),
            room.trailingAnchor.constraint(
                lessThanOrEqualTo: pill.leadingAnchor,
                constant: -Self.creditLineTrailingGap
            ),
            fills,
            room.bottomAnchor.constraint(equalTo: credit.bottomAnchor),
            room.heightAnchor.constraint(equalToConstant: 0),
            // A ceiling rather than a width, so that a long credit wraps.
            credit.trailingAnchor.constraint(lessThanOrEqualTo: room.trailingAnchor),
        ])
    }
}
#endif
