//
//  CommonsPhotoPinView.swift
//  OpenHikes
//
//  A Wikimedia Commons photograph on the map, drawn as the photograph: a camera
//  glyph would make the hiker open each one to find the lake among the car
//  parks.
//
//  It gives way: a search can find sixteen in a valley, so MapKit hides one
//  that a more important pin overlaps, and a zoom brings it back.
//
//  The *Community* tab draws photographs too close together as one thumbnail
//  with a count (`MapCommunityCommonsPhotos.swift`). Shared with the trail
//  maker (`MapTrailDraftPhotos.swift`). Each surface sets its own accessibility
//  identifier, because a tap does something different on each.
//

import MapKit
import OpenHikesData
#if canImport(UIKit)
import UIKit
#endif

#if os(iOS)
/// A thumbnail standing on the spot it was taken.
final class CommonsPhotoPinView: MKAnnotationView {
    /// The thumbnail's side, in points: a fingertip.
    static let side: CGFloat = 44
    private static let cornerRadius: CGFloat = 8
    private static let edge: CGFloat = 2
    /// Below the maker's stops and the community's hike markers, which are
    /// `.defaultHigh` and above, and above MapKit's own labels.
    private static let priority = MKFeatureDisplayPriority(rawValue: 500)
    private static let shadowOpacity: Float = 0.3
    private static let shadowRadius: CGFloat = 3
    private static let shadowDrop: CGFloat = 1
    private static let pixelsPerPoint: CGFloat = 3
    /// Dark under white figures and edged in white, so that it reads over a
    /// bright sky and a dark map alike.
    private static let countHeight: CGFloat = 18
    private static let countPadding: CGFloat = 5
    private static let countInset: CGFloat = 3
    private static let countFontSize: CGFloat = 12
    private static let countEdge: CGFloat = 1.5
    private static let countOpacity: CGFloat = 0.75

    private let imageView = UIImageView()
    /// How many photographs a group stands for, hidden on a single one.
    private let countLabel = UILabel()
    /// Which photograph is on screen, so that a decode that lands after the
    /// view was recycled onto another pin is dropped.
    private var shown: CommonsPhoto?
    private var loadTask: Task<Void, Never>?

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        centerOffset = CGPoint(x: 0, y: -Self.side / 2)
        canShowCallout = false
        displayPriority = Self.priority
        collisionMode = .rectangle
        backgroundColor = .white
        layer.cornerRadius = Self.cornerRadius
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = Self.shadowOpacity
        layer.shadowRadius = Self.shadowRadius
        layer.shadowOffset = CGSize(width: 0, height: Self.shadowDrop)
        imageView.frame = bounds.insetBy(dx: Self.edge, dy: Self.edge)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = Self.cornerRadius - Self.edge
        imageView.backgroundColor = .secondarySystemFill
        addSubview(imageView)
        countLabel.font = .monospacedDigitSystemFont(ofSize: Self.countFontSize, weight: .bold)
        countLabel.textColor = .white
        countLabel.textAlignment = .center
        countLabel.backgroundColor = UIColor.black.withAlphaComponent(Self.countOpacity)
        countLabel.layer.borderColor = UIColor.white.cgColor
        countLabel.layer.borderWidth = Self.countEdge
        countLabel.layer.cornerRadius = Self.countHeight / 2
        countLabel.clipsToBounds = true
        countLabel.isHidden = true
        addSubview(countLabel)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        shown = nil
        imageView.image = nil
    }

    /// Points the view at a photograph, or at the one drawn for a group of
    /// `count`. Cheap to call again with the same one.
    func show(_ photo: CommonsPhoto, standingFor count: Int = 1) {
        // A group is named by its size: the credit belongs to one picture of
        // several.
        accessibilityLabel = count > 1
            ? String(localized: "\(count) photos")
            : PhotoLicenseCredit.line(author: photo.credit.author, license: photo.credit.license)
        showCount(count)
        guard shown != photo else { return }
        shown = photo
        imageView.image = nil
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let decoded = await CommunityPhotoTile.decode(
                photo.fileURL,
                maxPixelSize: Int(Self.side * Self.pixelsPerPoint)
            )
            guard let self, shown == photo else { return }
            imageView.image = decoded
        }
    }

    /// The count in the top trailing corner, inside the thumbnail so that a tap
    /// on it lands on the pin.
    private func showCount(_ count: Int) {
        countLabel.isHidden = count < 2
        guard count > 1 else { return }
        countLabel.text = count.formatted()
        let width = max(Self.countHeight, countLabel.intrinsicContentSize.width + 2 * Self.countPadding)
        countLabel.frame = CGRect(
            x: Self.side - Self.countInset - width,
            y: Self.countInset,
            width: width,
            height: Self.countHeight
        )
    }
}
#endif
