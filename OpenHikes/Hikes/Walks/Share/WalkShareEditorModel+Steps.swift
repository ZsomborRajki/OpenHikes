//
//  WalkShareEditorModel+Steps.swift
//  OpenHikes
//
//  VoiceOver's way to arrange the share card, which has no drag or pinch.
//  Each goes through the model's `place(_:at:)` and `resize(_:to:)` like a
//  gesture's end does, so it is kept on the card by the same rules.
//

import CoreGraphics
import Foundation

extension WalkShareEditorModel {
    func step(_ widget: WalkShareWidget, _ step: WalkShareStep) {
        guard let boxSize = boxSizes[widget] else { return }
        place(
            widget,
            at: WalkShareLayout.stepped(center: layout[widget].center, step, boxSize: boxSize, canvas: canvasSize)
        )
    }

    func center(_ widget: WalkShareWidget) {
        guard let boxSize = boxSizes[widget] else { return }
        place(
            widget,
            at: WalkShareLayout.centered(center: layout[widget].center, boxSize: boxSize, canvas: canvasSize)
        )
    }

    /// One ``WalkShareLayout/scaleStep`` larger, or smaller when `larger` is
    /// false — and pulled back onto the card at the size that makes it, as a
    /// pinch against an edge is.
    func rescale(_ widget: WalkShareWidget, larger: Bool) {
        let before = layout[widget].scale
        let step = WalkShareLayout.scaleStep
        resize(widget, to: larger ? before * step : before / step)
        settleResize(of: widget, grownBy: layout[widget].scale / before)
    }

    /// Where `widget` is drawn and how big it is, as VoiceOver says it after
    /// a step: the ninth of the card and the scale, never points. `nil` for a
    /// box that is not measured yet.
    func spokenPlacement(of widget: WalkShareWidget) -> String? {
        guard let boxSize = boxSizes[widget] else { return nil }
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
