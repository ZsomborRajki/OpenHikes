//
//  WalkShareEditorModel+Steps.swift
//  OpenHikes
//
//  VoiceOver's way to arrange the share card, which has no drag or pinch.
//  Each goes through the model's `place(_:at:)` and `resize(_:to:)` like a
//  gesture's end does, so it is kept on the card by the same rules.
//  `boxSize` is the box as drawn now, which only the box itself has
//  measured.
//

import CoreGraphics
import Foundation

extension WalkShareEditorModel {
    func step(_ widget: WalkShareWidget, _ step: WalkShareStep, boxSize: CGSize) {
        place(
            widget,
            at: WalkShareLayout.stepped(center: layout[widget].center, step, boxSize: boxSize, canvas: canvasSize)
        )
    }

    func center(_ widget: WalkShareWidget, boxSize: CGSize) {
        place(
            widget,
            at: WalkShareLayout.centered(center: layout[widget].center, boxSize: boxSize, canvas: canvasSize)
        )
    }

    /// One ``WalkShareLayout/scaleStep`` larger, or smaller when `larger` is
    /// false — and pulled back onto the card at the size that makes it, as a
    /// pinch against an edge is.
    func rescale(_ widget: WalkShareWidget, larger: Bool, boxSize: CGSize) {
        let before = layout[widget].scale
        let step = WalkShareLayout.scaleStep
        resize(widget, to: larger ? before * step : before / step)
        let ratio = layout[widget].scale / before
        settleResize(of: widget, boxSize: CGSize(width: boxSize.width * ratio, height: boxSize.height * ratio))
    }

    /// Where `widget` is drawn and how big it is, as VoiceOver says it after
    /// a step: the ninth of the card and the scale, never points.
    func spokenPlacement(of widget: WalkShareWidget, boxSize: CGSize) -> String {
        let placement = layout[widget]
        let center = WalkShareLayout.drawnCenter(of: placement.center, boxSize: boxSize, canvas: canvasSize)
        let region = WalkShareLayout.region(of: center, canvas: canvasSize).spoken
        let size = placement.scale.formatted(.percent.precision(.fractionLength(0)))
        return String(
            localized: "\(region), at \(size)",
            comment: "VoiceOver, after a share card box moves: where it is (Top left…), then its size (125%)"
        )
    }
}
