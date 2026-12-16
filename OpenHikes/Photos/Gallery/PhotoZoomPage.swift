//
//  PhotoZoomPage.swift
//  OpenHikes
//
//  One photograph, as large as the screen allows, that a pinch or a double tap
//  makes larger.
//
//  A `UIScrollView` rather than a magnify gesture and an offset, because it is
//  what every photograph on the platform is zoomed in. It keeps the point
//  between the fingers under them, it bounces and slows as the hiker expects,
//  and it hands a drag on to the pager at the edge of the picture, which is
//  how a zoomed photograph is still swiped past.
//

import SwiftUI
import UIKit

/// A photograph's page, over ``PhotoZoomScrollView``.
struct PhotoZoomPage: UIViewRepresentable {
    let source: PhotoGallerySource
    let image: UIImage
    let label: String

    @Environment(\.photoGallery) private var gallery
    /// Set only inside the full-screen gallery, where a tap shows and hides
    /// the bars. The share form's pages take none.
    @Environment(\.photoGalleryPages) private var pages

    func makeUIView(context: Context) -> PhotoZoomScrollView {
        let view = PhotoZoomScrollView()
        view.show(image, of: source)
        pages?.add(view)
        return view
    }

    func updateUIView(_ view: PhotoZoomScrollView, context: Context) {
        view.accessibilityLabel = label
        if pages != nil, let gallery {
            view.onTap = { [weak gallery] in gallery?.toggleBars() }
            view.accessibilityCustomActions = Self.turns(of: gallery)
        }
        guard view.show(image, of: source) else { return }
        pages?.pictureDidChange(in: view)
    }

    private static func turns(of gallery: PhotoGallery) -> [UIAccessibilityCustomAction] {
        PhotoGalleryTurn.allCases.map { turn in
            UIAccessibilityCustomAction(name: turn.name) { [weak gallery] _ in
                gallery?.turn(by: turn.rawValue)
                return gallery != nil
            }
        }
    }
}

/// The next photograph and the one before, for somebody whose swipe is
/// VoiceOver's own.
nonisolated private enum PhotoGalleryTurn: Int, CaseIterable {
    case next = 1
    case previous = -1

    var name: String {
        switch self {
        case .next: String(localized: "Next photo")
        case .previous: String(localized: "Previous photo")
        }
    }
}

extension View {
    /// Gives a page with no photograph on it what ``PhotoZoomPage`` gives one
    /// that has: a tap that shows and hides the bars, and the turns VoiceOver
    /// asks for. The bars stay as they were left from one page to the next, so
    /// without it a hiker who put them away has no *Back* here.
    ///
    /// Does nothing outside the full-screen gallery, as a photograph's page
    /// does.
    func photoGalleryPlaceholder() -> some View {
        modifier(PhotoGalleryPlaceholder())
    }
}

private struct PhotoGalleryPlaceholder: ViewModifier {
    @Environment(\.photoGallery) private var gallery
    @Environment(\.photoGalleryPages) private var pages

    func body(content: Content) -> some View {
        if pages != nil, let gallery {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .onTapGesture { gallery.toggleBars() }
                .accessibilityActions {
                    ForEach(PhotoGalleryTurn.allCases, id: \.self) { turn in
                        Button(turn.name) { gallery.turn(by: turn.rawValue) }
                    }
                }
        } else {
            content
        }
    }
}

final class PhotoZoomScrollView: UIScrollView, UIScrollViewDelegate {
    /// How far a double tap goes in.
    static let doubleTapScale: CGFloat = 2.5
    /// The least a pinch can always go in, however few pixels there are.
    static let leastMaximumScale: CGFloat = 4

    let picture = UIImageView()
    private(set) var source: PhotoGallerySource?
    var onTap: (() -> Void)?

    /// The size the picture was last laid out for, so a pass of layout with
    /// nothing new in it leaves the hiker's zoom alone.
    private var laidOutFor: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        // The photograph is centered in the whole screen, with the bars over
        // it: following the safe area would have it jump as they come and go.
        contentInsetAdjustmentBehavior = .never
        picture.contentMode = .scaleAspectFit
        picture.accessibilityIgnoresInvertColors = true
        addSubview(picture)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.require(toFail: doubleTap)
        addGestureRecognizer(tap)

        isAccessibilityElement = true
        accessibilityTraits = [.image, .supportsZoom]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("A photograph's page is created in code only")
    }

    var isZoomed: Bool { zoomScale > minimumZoomScale }

    /// Where the photograph is drawn now, in `view`'s space.
    func pictureFrame(in view: UIView) -> CGRect {
        picture.convert(picture.bounds, to: view)
    }

    /// Draws `image`, and says whether that changed anything.
    ///
    /// The thumbnail a page opens on and the full picture that replaces it are
    /// one photograph, so a hiker who has already zoomed in keeps their place.
    @discardableResult func show(_ image: UIImage, of source: PhotoGallerySource) -> Bool {
        guard picture.image !== image || self.source != source else { return false }
        let isAnother = self.source != source
        self.source = source
        picture.image = image
        if isAnother || !isZoomed { laidOutFor = .zero }
        setNeedsLayout()
        return true
    }

    func zoomOut(animated: Bool) {
        setZoomScale(minimumZoomScale, animated: animated)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitIfNeeded()
        center()
    }

    /// Fits the photograph to the page when either has changed, a phone turned
    /// on its side included.
    private func fitIfNeeded() {
        guard let image = picture.image, !bounds.isEmpty, laidOutFor != bounds.size else { return }
        laidOutFor = bounds.size
        zoomScale = minimumZoomScale
        let fitted = PhotoGalleryFlight.fittedRect(for: image.size, in: CGRect(origin: .zero, size: bounds.size))
        picture.frame = CGRect(origin: .zero, size: fitted.size)
        contentSize = fitted.size
        // As far in as the picture has pixels for, and never less than a pinch
        // should be able to go.
        let pixels = image.size.width * image.scale
        let drawn = max(fitted.width * max(traitCollection.displayScale, 1), 1)
        maximumZoomScale = max(Self.leastMaximumScale, pixels / drawn)
        updateScrolling()
    }

    /// Keeps a photograph smaller than the page in the middle of it.
    private func center() {
        let horizontal = max((bounds.width - contentSize.width) / 2, 0)
        let vertical = max((bounds.height - contentSize.height) / 2, 0)
        let insets = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        if contentInset != insets { contentInset = insets }
    }

    /// A photograph at its own size has nowhere to scroll, and one that took
    /// the drag anyway would keep it from the pager and from the drag that
    /// puts the photograph away.
    private func updateScrolling() {
        panGestureRecognizer.isEnabled = isZoomed
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        center()
        updateScrolling()
    }

    @objc private func tapped() {
        onTap?()
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        zoom(isZoomed ? minimumZoomScale : Self.doubleTapScale, at: recognizer.location(in: picture))
    }

    private func zoom(_ scale: CGFloat, at point: CGPoint) {
        guard scale > minimumZoomScale else {
            zoomOut(animated: true)
            return
        }
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        zoom(to: CGRect(origin: origin, size: size), animated: true)
    }

    // MARK: - VoiceOver's own zoom

    override func accessibilityZoomIn(at point: CGPoint) -> Bool {
        guard zoomScale < maximumZoomScale else { return false }
        zoom(min(zoomScale * 2, maximumZoomScale), at: picture.convert(point, from: nil))
        return true
    }

    override func accessibilityZoomOut(at point: CGPoint) -> Bool {
        guard isZoomed else { return false }
        zoom(zoomScale / 2, at: picture.convert(point, from: nil))
        return true
    }
}

/// The pages a full-screen gallery has built, as its stage reaches them.
///
/// The stage flies a picture of its own between a tile and the page, so the
/// page has to be empty while it does. That is a view hidden and shown by
/// UIKit in the frame it is asked for, where a flag read by a SwiftUI body
/// would be a frame late, with two of the same photograph on screen.
final class PhotoGalleryPages {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Weak, so a page the pager has let go of is gone from here with it.
    private let views = NSHashTable<PhotoZoomScrollView>.weakObjects()

    /// Whether every page draws nothing, because its photograph is in the air.
    var areEmptied = false {
        didSet { views.allObjects.forEach { $0.picture.isHidden = areEmptied } }
    }

    /// Told when a page has a better picture than the one it opened on.
    var onPicture: ((PhotoGallerySource, UIImage) -> Void)?

    func add(_ view: PhotoZoomScrollView) {
        views.add(view)
        view.picture.isHidden = areEmptied
        pictureDidChange(in: view)
    }

    func pictureDidChange(in view: PhotoZoomScrollView) {
        guard let source = view.source, let image = view.picture.image else { return }
        onPicture?(source, image)
    }

    func view(showing source: PhotoGallerySource) -> PhotoZoomScrollView? {
        views.allObjects.first { $0.source == source && $0.window != nil }
    }

    /// Puts every page but `source`'s back to its own size, so a photograph
    /// zoomed into and swiped past is whole again on the way back.
    func settle(on source: PhotoGallerySource) {
        for view in views.allObjects where view.source != source && view.isZoomed {
            view.zoomOut(animated: false)
        }
    }
}

extension EnvironmentValues {
    /// Where a full-screen gallery's pages are kept, and `nil` everywhere but
    /// inside one.
    @Entry var photoGalleryPages: PhotoGalleryPages?
}
