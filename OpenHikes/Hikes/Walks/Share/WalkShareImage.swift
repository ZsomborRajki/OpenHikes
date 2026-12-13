//
//  WalkShareImage.swift
//  OpenHikes
//
//  A walk's share card on its way to the share sheet, drawn only once the
//  hiker has picked where it is going.
//
//  The share item is built every time the layout settles, and a drawn card is
//  a few megabytes of JPEG, so it carries what to draw rather than the
//  drawing: the system calls the exporter once, for the destination chosen,
//  and the card is rendered then.
//

import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct WalkShareImage: Transferable, Sendable {
    let card: WalkShareCard
    /// What the card is drawn on, or `nil` for the hike's own colour.
    var picture: WalkSharePicture?
    /// With every box that is not on the card in ``WalkShareLayout/hidden``.
    let layout: WalkShareLayout
    let photoFrame: WalkSharePhotoFrame
    /// The card's size in the editor, in points. The export draws at exactly
    /// this size and a larger pixel scale, which is what makes it the
    /// editor's picture. Its shape is the layout's
    /// (``WalkShareLayout/format``), so the picture comes out that shape too.
    let canvas: CGSize

    /// The picture's width in pixels, whatever its shape.
    static let pixelWidth = WalkShareFormat.pixelWidth
    static let quality: CGFloat = 0.9

    struct RenderFailed: Error {}

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { image in
            guard let data = await image.render() else { throw RenderFailed() }
            return data
        }
        .suggestedFileName { image in
            GPXExport.shareCardFileName(hikeTitle: image.card.figures.title, walkedOn: image.card.figures.startedAt)
        }
    }

    /// The card as JPEG, or `nil` for a card with no size yet.
    @MainActor
    func render() -> Data? {
        guard canvas.width > 0, canvas.height > 0 else { return nil }
        let renderer = ImageRenderer(content: WalkShareCanvas(size: canvas) {
            WalkSharePictureLayer(picture: picture, frame: photoFrame, tint: card.tint, size: canvas)
        } frost: { patches in
            WalkShareFrostLayer(picture: picture, frame: photoFrame, tint: card.tint, size: canvas, patches: patches)
        } box: { widget in
            if !layout.hidden.contains(widget) {
                WalkSharePlacedBox(widget: widget, card: card, layout: layout, size: canvas)
            }
        })
        renderer.scale = Self.pixelWidth / canvas.width
        renderer.isOpaque = true
        return renderer.uiImage?.jpegData(compressionQuality: Self.quality)
    }
}
