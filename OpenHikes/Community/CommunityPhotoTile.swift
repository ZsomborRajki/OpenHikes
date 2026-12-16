//
//  CommunityPhotoTile.swift
//  OpenHikes
//
//  One downloaded photograph in the preview strip.
//
//  Its own small view, and its own small decode, because these pictures are
//  not in ``HikePhotoStore`` and must not be: they belong to somebody else's
//  hike and exist only for as long as the screen previewing it. Routing them
//  through the store to get its thumbnail cache would mean writing files into
//  the hiker's own photo directory for a hike they have not imported — which
//  is exactly the state ``HikePhotoStore/reclaimOrphans(claimedBy:)`` sweeps
//  away at the next launch, so the cache would be both wrong and temporary.
//
//  The decode is bounded and off the main actor, for the same reason every
//  other decode in this app is: a full-size frame on the main thread is a
//  dropped frame per picture, and the strip draws several at once.
//
//  A tile keeps the file its picture came from beside the picture, because
//  both strips that draw one key their tiles by position. On the preview a
//  contributor blocked in the gallery takes their set out of the strip, and
//  a set landing late moves every Commons picture after it along, so the
//  tile at a position is handed another file and keeps its state. It used to
//  keep its picture too: it decoded only while it had none, so it went on
//  drawing the last file's — a blocked contributor's photograph, under the
//  next set's name.
//
//  A tile says *Loading* until its picture is drawn, and *unavailable* if
//  its file cannot be read: a screen reader hears that the square is not
//  the photograph yet, as it hears from the strip's heading while Commons is
//  asked, and a test waits for the picture rather than for the button. A
//  square still decoding is no measure of a picture that fills it — see
//  ``photoTileClip(cornerRadius:)``.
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
    /// decoration.
    ///
    /// Both are real cases and the difference is what the tile is *inside*. On
    /// the review screen it sits under its own remove button and says nothing
    /// a reviewer has not already heard from the section header, so it is
    /// hidden. In the preview's strip it is the label of a button that opens
    /// the picture, and a button whose entire content is hidden is a button
    /// with no accessibility element at all — not a silent one, an absent one.
    /// So the name lives here rather than on the button around it, which is
    /// the shape ``HikePhotoThumbnail`` already has for the same reason.
    var label: String?

    @State private var picture: Picture?

    /// What the decode of a file answered: its picture, or `nil` for a file
    /// that could not be read.
    struct Picture {
        let url: URL
        let image: PhotoImage?

        /// The picture, if it is `url`'s, and otherwise `nil`: a tile handed
        /// another file draws the placeholder while the new one decodes,
        /// never the last one's picture.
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
                // Not a spinner: a strip of eight spinners is noise, and the
                // decode is short. A still placeholder holds the layout so the
                // row does not jump as each one lands — the one a Commons
                // photograph still downloading is drawn as, so a tile that
                // takes its place looks the same until its picture is in.
                Placeholder(size: size)
            }
        }
        .frame(width: size, height: size)
        .photoTileClip(cornerRadius: Self.cornerRadius)
        .photoGallerySource(.file(url), image: picture?.image(of: url), cornerRadius: Self.cornerRadius)
        .task(id: url) { await load() }
        // One element either way, so a decode that lands does not turn one
        // tile into two stops. Which of the two it is comes from ``label``.
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isLoading ? String(localized: "Loading") : "")
        .accessibilityHidden(label == nil)
    }

    /// Whether the picture is still to come — see this file's header.
    private var isLoading: Bool {
        picture?.url != url
    }

    private var accessibilityLabel: String {
        guard let label else { return "" }
        return picture?.isUnreadable(url) == true ? String(localized: "\(label), unavailable") : label
    }

    private func load() async {
        await Self.load(url, over: picture, maxPixelSize: Int(size * 3)) { decoded in
            // A dissolve rather than a cut, so a strip filling in as its
            // photographs land reads as one row settling, not a row flashing.
            withAnimation(.easeOut(duration: Self.pictureFade)) { picture = decoded }
        }
    }

    /// `url`'s picture, handed to `show` — unless `current` is already its
    /// picture, which a tile scrolled back into view keeps rather than
    /// decoding again.
    ///
    /// Asked of the file rather than of whether there is a picture at all,
    /// for the reason the top of this file gives: a tile handed another file
    /// decodes that one, and a file that cannot be read leaves it on the
    /// placeholder rather than on the last file's picture. Such a file is
    /// read again when the tile comes back into view, as it always was.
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

    /// The decode behind every reader of these files: this tile, the full
    /// page ``CommunityPhotoViewer`` opens one at, and the picture in a map
    /// pin's callout, which is a `UIImageView` inside MapKit's own view — see
    /// ``CommunityPhotoMapAnnotation``.
    ///
    /// Shared rather than written out in each, because the bound, the
    /// orientation transform and the off-main hop are decisions about *these*
    /// files, and a second copy of them is how one reader ends up handling a
    /// rotated photograph differently from another.
    ///
    /// `@concurrent` rather than a bare `nonisolated async`: the latter runs
    /// on its caller's executor under `SWIFT_APPROACHABLE_CONCURRENCY`, and
    /// the caller is a SwiftUI `.task` on the main actor.
    @concurrent
    static func decode(_ url: URL, maxPixelSize: Int) async -> PhotoImage? {
        guard let cgImage = PhotoDownsampling.image(at: url, maxPixelSize: maxPixelSize) else { return nil }
        return PhotoImage(cgImage: cgImage)
    }

    /// The same picture, handed to `show` only while the task that asked
    /// still owns what it draws: the form every `.task(id:)` over these files
    /// reads through.
    ///
    /// SwiftUI cancels the task it replaces and starts the next without
    /// waiting, and a decode cannot be cut short, so the last file's picture
    /// can come back after the new one's has been drawn — and stay, because
    /// the newer task has finished. Asked on the main actor, where SwiftUI
    /// cancels, so nothing can come between the check and the write. See
    /// ``HikePhotoLoader/thumbnail(for:in:show:)``.
    static func decode(_ url: URL, maxPixelSize: Int, show: (PhotoImage?) -> Void) async {
        let image = await decode(url, maxPixelSize: maxPixelSize)
        guard !Task.isCancelled else { return }
        show(image)
    }
}

extension CommunityPhotoTile {
    /// Where a photograph is not drawn yet: a still square with a faint photo
    /// symbol, the shape of an album with no artwork.
    ///
    /// Still, deliberately. A block that pulses or shimmers is another
    /// platform's idiom; iOS draws a placeholder that waits, and says work is
    /// in progress with a spinner where it is owed — beside the strip's
    /// heading, in a curated route's preview. See
    /// `CommunityHikeView+CommonsPhotos.swift`.
    struct Placeholder: View {
        /// The symbol's size, as a share of the square's side: there to be
        /// seen, and small enough not to be read as a picture.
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
