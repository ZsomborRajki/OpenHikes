//
//  PhotoGallerySource.swift
//  OpenHikes
//
//  Which photographs on screen a full-screen gallery can fly out of, and back
//  into.
//
//  A tile in a strip, the picture at the head of a card and the one in a map
//  pin's callout are all the same thing to a gallery: a place on the screen
//  where this photograph is already drawn. Each puts a
//  ``PhotoGalleryAnchorView`` behind its picture, which says which photograph
//  it is and has the picture to hand.
//
//  **A `UIView` rather than a frame reported up.** The gallery asks where a
//  tile is twice in its life, as it opens and as it closes, and a strip that
//  reported its tiles' frames would be writing them at display rate through
//  every scroll to answer. A view can be asked when it matters, and answers
//  for whatever moved it: the strip, the sheet, or the phone turned while the
//  gallery was up, which builds every tile again in the sheet's other host.
//

import SwiftUI
import UIKit

/// A photograph as the gallery and the tiles that draw it name it.
nonisolated enum PhotoGallerySource: Hashable, Sendable {
    /// A downloaded one, by the file it is in: a shared hike's, or one from
    /// Wikimedia Commons. Not by its place in the gallery, which moves when
    /// photographs land ahead of it.
    case file(URL)
    /// One of the hiker's own, by its row.
    case hike(UUID)

    /// The hiker's own photograph this names, for a strip of theirs.
    var hikePhotoID: UUID? {
        guard case .hike(let id) = self else { return nil }
        return id
    }

    /// The file this names, for a strip of downloaded ones.
    var fileURL: URL? {
        guard case .file(let url) = self else { return nil }
        return url
    }
}

/// Stands behind a drawn photograph, and knows which one it is.
final class PhotoGalleryAnchorView: UIView {
    /// The least of a tile that has to be on screen for a photograph to fly
    /// back into it. Less, and it would land on the edge of a strip, or on the
    /// search field the tile has scrolled under.
    static let visibleShare: CGFloat = 0.5

    var source: PhotoGallerySource?
    /// The picture as the tile has it, or `nil` while it draws a placeholder,
    /// which nothing can fly out of.
    var image: UIImage?
    var cornerRadius: CGFloat = 0
    /// Whether this is a pin's callout, which is flown into only when it is
    /// what the hiker touched: a strip draws the same photograph where they
    /// were looking.
    var isOnMap = false
    /// Told when the photograph leaves its tile and when it is back, so the
    /// tile can stand empty while its picture is in the air.
    var onEmptied: ((Bool) -> Void)?
    /// Given the picture of ``source`` a page of the gallery has found on this
    /// device, while this had none.
    var onPictureFound: ((UIImage) -> Void)?

    weak var sources: PhotoGallerySources? {
        didSet { sources?.add(self) }
    }

    var isEmptied = false {
        didSet {
            guard isEmptied != oldValue else { return }
            onEmptied?(isEmptied)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("A photograph's anchor is created in code only")
    }

    /// Where the tile is, in `view`'s own space, or `nil` when too little of
    /// it is on screen to fly to.
    ///
    /// The whole of it rather than the part that shows: a tile half scrolled
    /// off its strip is still drawn at its own size.
    func visibleFrame(in view: UIView) -> CGRect? {
        guard let window, !bounds.isEmpty else { return nil }
        let frame = convert(bounds, to: window)
        var visible = frame.intersection(window.bounds)
        var ancestor = superview
        while let current = ancestor, current !== window, !visible.isNull {
            if current.clipsToBounds {
                visible = visible.intersection(current.convert(current.bounds, to: window))
            }
            ancestor = current.superview
        }
        guard !visible.isNull,
              visible.width * visible.height >= frame.width * frame.height * Self.visibleShare
        else { return nil }
        // Through the windows, because the tile is in one and the gallery in
        // another: a view converts only within its own.
        guard let other = view.window else { return nil }
        return view.convert(other.convert(frame, from: window), from: other)
    }
}

/// Every photograph on screen a gallery could fly out of.
final class PhotoGallerySources {
    /// Weak, so a tile scrolled out of a lazy strip is gone from here with it.
    private let anchors = NSHashTable<PhotoGalleryAnchorView>.weakObjects()
    /// The one the hiker touched, when that is known — see ``willOpen(from:)``.
    private weak var touched: PhotoGalleryAnchorView?

    func add(_ anchor: PhotoGalleryAnchorView) {
        anchors.add(anchor)
    }

    /// Says which of two places drawing the same photograph the gallery is
    /// being opened from: a pin's callout, over a strip that may show it too.
    func willOpen(from anchor: PhotoGalleryAnchorView) {
        touched = anchor
    }

    /// The place to fly `source` out of or back into: the one the hiker
    /// touched while it still draws that photograph, and any other that does
    /// otherwise.
    func anchor(for source: PhotoGallerySource, visibleIn view: UIView) -> PhotoGalleryAnchorView? {
        func isUsable(_ anchor: PhotoGalleryAnchorView) -> Bool {
            anchor.source == source && anchor.image != nil && anchor.visibleFrame(in: view) != nil
        }
        if let touched, isUsable(touched) { return touched }
        return anchors.allObjects.first { !$0.isOnMap && isUsable($0) }
    }

    /// The picture a tile already has of `source`, for a page to draw until
    /// its own is decoded.
    func image(for source: PhotoGallerySource) -> UIImage? {
        anchors.allObjects.first { $0.source == source && $0.image != nil }?.image
    }

    /// The places that name `source` and draw a placeholder for it.
    func placeholders(for source: PhotoGallerySource) -> [PhotoGalleryAnchorView] {
        anchors.allObjects.filter { $0.source == source && $0.image == nil }
    }

    func forgetTouch() {
        touched = nil
    }
}

extension EnvironmentValues {
    /// The gallery this screen's photographs open in, or `nil` in a preview or
    /// a test that has none: the tiles then draw and open as ever, with
    /// nothing to fly out of.
    @Entry var photoGallery: PhotoGallery?
}

extension View {
    /// Marks this as where `source` is drawn, so the full-screen gallery flies
    /// out of it and back into it.
    ///
    /// - Parameters:
    ///   - image: The picture as this view has it, or `nil` while it draws
    ///     something else.
    ///   - onPictureFound: See ``PhotoGalleryAnchorView/onPictureFound``.
    func photoGallerySource(
        _ source: PhotoGallerySource,
        image: UIImage?,
        cornerRadius: CGFloat,
        onPictureFound: ((UIImage) -> Void)? = nil
    ) -> some View {
        modifier(
            PhotoGallerySourceModifier(
                source: source,
                image: image,
                cornerRadius: cornerRadius,
                onPictureFound: onPictureFound
            )
        )
    }

    /// Keeps the photograph the gallery is on in view in this strip, under the
    /// gallery, so it has a tile to fly back into.
    ///
    /// - Parameter id: What the strip's `ForEach` knows a photograph by, or
    ///   `nil` for one it does not draw.
    func followsPhotoGallery<ID: Hashable>(id: @escaping (PhotoGallerySource) -> ID?) -> some View {
        modifier(PhotoGalleryFollower(id: id))
    }
}

private struct PhotoGallerySourceModifier: ViewModifier {
    let source: PhotoGallerySource
    let image: UIImage?
    let cornerRadius: CGFloat
    let onPictureFound: ((UIImage) -> Void)?

    @Environment(\.photoGallery) private var gallery
    /// The tile's own rather than the gallery's, so a flight redraws the one
    /// tile it is about and no other.
    @State private var isEmptied = false

    /// At once. The tap that opens a gallery is inside the animation of the
    /// tile's own button being let go, and a tile that faded with it stood
    /// there under its own photograph for half of the flight.
    private func empty(_ isEmptied: Bool) {
        var atOnce = Transaction()
        atOnce.disablesAnimations = true
        withTransaction(atOnce) { self.isEmptied = isEmptied }
    }

    func body(content: Content) -> some View {
        content
            .opacity(isEmptied ? 0 : 1)
            .background {
                if let gallery {
                    PhotoGalleryAnchor(
                        source: source,
                        image: image,
                        cornerRadius: cornerRadius,
                        sources: gallery.sources,
                        onEmptied: empty,
                        onPictureFound: onPictureFound
                    )
                }
            }
    }
}

private struct PhotoGalleryAnchor: UIViewRepresentable {
    let source: PhotoGallerySource
    let image: UIImage?
    let cornerRadius: CGFloat
    let sources: PhotoGallerySources
    let onEmptied: (Bool) -> Void
    let onPictureFound: ((UIImage) -> Void)?

    func makeUIView(context: Context) -> PhotoGalleryAnchorView {
        let view = PhotoGalleryAnchorView()
        view.sources = sources
        return view
    }

    func updateUIView(_ view: PhotoGalleryAnchorView, context: Context) {
        view.source = source
        view.image = image
        view.cornerRadius = cornerRadius
        view.onEmptied = onEmptied
        view.onPictureFound = onPictureFound
    }
}

/// Reads the gallery's page in a body of its own, so a page turned redraws
/// neither the strip nor the screen it is on.
private struct PhotoGalleryFollower<ID: Hashable>: ViewModifier {
    let id: (PhotoGallerySource) -> ID?

    @Environment(\.photoGallery) private var gallery

    func body(content: Content) -> some View {
        ScrollViewReader { strip in
            content.onChange(of: gallery?.page) { _, page in
                guard let page, let target = id(page) else { return }
                strip.scrollTo(target, anchor: .center)
            }
        }
    }
}
