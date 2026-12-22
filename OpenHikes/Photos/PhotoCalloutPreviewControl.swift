//
//  PhotoCalloutPreviewControl.swift
//  OpenHikes
//
//  The box a photograph is drawn in inside a MapKit callout, and the glyph
//  that stands in for one that is not there yet.
//
//  Two subclasses draw one: ``PhotoCalloutPreview`` for the hiker's own
//  pictures and ``CommunityPhotoCalloutPreview`` for a stranger's. Which
//  photograph it is, how it is loaded, what a missing one shows and what
//  VoiceOver says are theirs.
//

import UIKit

#if os(iOS)
/// The shared chrome of a photo pin's callout preview.
class PhotoCalloutPreviewControl: UIControl {
    /// Wide enough to read as a photograph and narrow enough that MapKit's
    /// callout doesn't have to stretch around it, at the 4:3 a phone camera
    /// produces.
    nonisolated static let previewWidth: CGFloat = 180
    nonisolated static let previewHeight: CGFloat = 135
    nonisolated static let cornerRadius: CGFloat = 10
    /// The glyph standing in for a picture that could not be decoded.
    nonisolated static let placeholderPointSize: CGFloat = 28

    /// The picture, or the glyph standing in for one.
    ///
    /// Owned here because the constraints below are what give it its size, and
    /// a subclass that held its own would be laying the box out a second time.
    let imageView = UIImageView()

    /// What lets the full-screen gallery fly out of the callout and back into
    /// it — see ``PhotoGallerySource``.
    let galleryAnchor = PhotoGalleryAnchorView()

    /// - Parameter accessibilityIdentifier: The name a UI test asks for this
    ///   preview by. Per subclass rather than shared: the hiker's own pictures
    ///   and a stranger's are two different things to find on one map, and the
    ///   suites that look for them assert them apart.
    init(accessibilityIdentifier: String) {
        super.init(frame: .zero)
        buildHierarchy(accessibilityIdentifier: accessibilityIdentifier)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("A photo callout preview is created in code only")
    }

    /// What a tap on this preview means, which is the one thing every subclass
    /// has to answer for itself.
    ///
    /// The target is added once, below, so a subclass that forgets to override
    /// this gets a preview that does nothing rather than one that opens the
    /// wrong photograph.
    @objc func handleTap() {
        // Nothing by default. See above.
    }

    /// Draws `image`, and says which photograph it is to the gallery a tap
    /// opens.
    func showPicture(_ image: UIImage, of source: PhotoGallerySource) {
        imageView.contentMode = .scaleAspectFill
        imageView.image = image
        galleryAnchor.source = source
        galleryAnchor.image = image
    }

    /// A glyph rather than a spinner, for the reason the gallery strip's tiles
    /// use one: a thumbnail already on disk arrives within a frame or two, and
    /// a spinner that appears and vanishes reads as a glitch.
    ///
    /// Which glyph carries the whole difference between "in a moment" and "not
    /// here at all", exactly as the strip's tiles do — so the symbol is the
    /// caller's to choose and never this method's.
    func showPlaceholder(_ symbolName: String) {
        galleryAnchor.image = nil
        imageView.contentMode = .center
        imageView.tintColor = .tertiaryLabel
        imageView.image = UIImage(
            systemName: symbolName,
            withConfiguration: UIImage.SymbolConfiguration(
                pointSize: Self.placeholderPointSize
            )
        )
    }

    private func buildHierarchy(accessibilityIdentifier: String) {
        translatesAutoresizingMaskIntoConstraints = false
        clipsToBounds = true
        layer.cornerRadius = Self.cornerRadius
        layer.cornerCurve = .continuous

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.clipsToBounds = true
        imageView.backgroundColor = .secondarySystemFill
        // The control answers the touch, not the picture inside it.
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

        galleryAnchor.frame = bounds
        galleryAnchor.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        galleryAnchor.cornerRadius = Self.cornerRadius
        galleryAnchor.isOnMap = true
        galleryAnchor.onEmptied = { [weak self] in self?.imageView.alpha = $0 ? 0 : 1 }
        insertSubview(galleryAnchor, belowSubview: imageView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.previewWidth),
            heightAnchor.constraint(equalToConstant: Self.previewHeight),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        addTarget(self, action: #selector(handleTap), for: .touchUpInside)

        // One element with a button trait: what is inside is a picture
        // VoiceOver cannot describe, so the label a subclass sets is the whole
        // of what it says.
        isAccessibilityElement = true
        accessibilityTraits = .button
        self.accessibilityIdentifier = accessibilityIdentifier
    }
}
#endif
