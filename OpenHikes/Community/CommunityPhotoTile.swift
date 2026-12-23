//
//  CommunityPhotoTile.swift
//  OpenHikes
//
//  One downloaded photograph in the preview strip.
//
//  It decodes its own file and never goes through ``HikePhotoStore``, because
//  the picture belongs to somebody else's hike and exists only as long as the
//  screen that previews it.
//
//  **A tile keeps the file its picture came from beside the picture**, because
//  the strips key their tiles by position. A blocked contributor's set leaving,
//  or a set landing late, hands the tile another file while it keeps its state,
//  and it must not go on drawing the last one's photograph under the next one's
//  name.
//
//  It says *Loading* until its picture is drawn, and *unavailable* if its file
//  cannot be read.
//

import SwiftUI
import UIKit

struct CommunityPhotoTile: View {
    static let cornerRadius: CGFloat = 8
    /// How long a decoded picture takes to dissolve in over the placeholder.
    private static let pictureFade: TimeInterval = 0.2

    let url: URL
    let size: CGFloat
    /// What a screen reader calls this picture, or `nil` where the tile is
    /// decoration, as it is under the reviewer's own remove button.
    ///
    /// Set where the tile is the label of a button: one whose whole content is
    /// hidden has no accessibility element at all.
    var label: String?

    @State private var picture: Picture?

    /// What the decode of a file answered: its picture, or `nil` for a file
    /// that could not be read.
    struct Picture {
        let url: URL
        let image: PhotoImage?

        /// The picture, if it is `url`'s. Otherwise `nil`, so the placeholder
        /// is drawn while the new file decodes.
        func image(of url: URL) -> PhotoImage? {
            self.url == url ? image : nil
        }

        /// Whether `url` was read and answered nothing.
        func isUnreadable(_ url: URL) -> Bool {
            self.url == url && image == nil
        }
    }

    var body: some View {
        Group {
            if let image = picture?.image(of: url) {
                Image(photoImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                // Not a spinner: the decode is short, and a still placeholder
                // keeps the row from jumping.
                Placeholder(size: size)
            }
        }
        .frame(width: size, height: size)
        .photoTileClip(cornerRadius: Self.cornerRadius)
        .photoGallerySource(.file(url), image: picture?.image(of: url), cornerRadius: Self.cornerRadius)
        .task(id: url) { await load() }
        // One element either way, so that a decode that lands does not make two
        // stops of one tile.
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isLoading ? String(localized: "Loading") : "")
        .accessibilityHidden(label == nil)
    }

    /// Whether the picture is still to come.
    private var isLoading: Bool {
        picture?.url != url
    }

    private var accessibilityLabel: String {
        guard let label else { return "" }
        return picture?.isUnreadable(url) == true ? String(localized: "\(label), unavailable") : label
    }

    private func load() async {
        await Self.load(url, over: picture, maxPixelSize: Int(size * 3)) { decoded in
            withAnimation(.easeOut(duration: Self.pictureFade)) { picture = decoded }
        }
    }

    /// `url`'s picture, handed to `show`, unless `current` is already its
    /// picture, which a tile scrolled back into view keeps. A file that could
    /// not be read is read again.
    static func load(
        _ url: URL,
        over current: Picture?,
        maxPixelSize: Int,
        show: (Picture) -> Void
    ) async {
        guard current?.image(of: url) == nil else { return }
        await decode(url, maxPixelSize: maxPixelSize) { image in
            show(Picture(url: url, image: image))
        }
    }

    /// The decode behind every reader of these files: this tile, a page of
    /// ``CommunityPhotoViewer`` and a map pin's callout
    /// (``CommunityPhotoMapAnnotation``).
    ///
    /// `@concurrent`, because the caller is a SwiftUI `.task` on the main
    /// actor.
    @concurrent
    static func decode(_ url: URL, maxPixelSize: Int) async -> PhotoImage? {
        guard let cgImage = PhotoDownsampling.image(at: url, maxPixelSize: maxPixelSize) else { return nil }
        return PhotoImage(cgImage: cgImage)
    }

    /// The same picture, handed to `show` only while the task that asked still
    /// owns what it draws: the form every `.task(id:)` over these files reads
    /// through.
    ///
    /// SwiftUI starts the next task without waiting for the one it cancels, and
    /// a decode cannot be cut short, so the last file's picture can come back
    /// after the new one's. Asked on the main actor, where SwiftUI cancels, so
    /// nothing comes between the check and the write.
    static func decode(_ url: URL, maxPixelSize: Int, show: (PhotoImage?) -> Void) async {
        let image = await decode(url, maxPixelSize: maxPixelSize)
        guard !Task.isCancelled else { return }
        show(image)
    }
}

extension CommunityPhotoTile {
    /// Where a photograph is not drawn yet: a still square with a faint photo
    /// symbol. Work in progress is said by the spinner beside the strip's
    /// heading.
    struct Placeholder: View {
        /// The symbol's size, as a share of the square's side.
        private static let symbolShare = 0.25

        let size: CGFloat

        var body: some View {
            Rectangle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "photo")
                        .font(.system(size: size * Self.symbolShare))
                        .foregroundStyle(.tertiary)
                }
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: CommunityPhotoTile.cornerRadius))
                .accessibilityHidden(true)
        }
    }
}
