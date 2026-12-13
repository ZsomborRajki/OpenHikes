//
//  WalkShareEditableBox.swift
//  OpenHikes
//
//  A box on the share card that a finger can move and pinch, and VoiceOver
//  can step about with named actions — see `WalkShareBoxActions`.
//
//  The gesture's progress is this view's own `@GestureState`, so a drag
//  re-renders this box and nothing above it; the model hears once, when the
//  finger lifts. The box fills the whole card so it can draw its guides
//  across it, but only the box itself takes touches — the rest of the layer
//  is empty, and a touch there reaches the box or the picture underneath.
//
//  A dragged box is pulled onto the lines it comes close to, and each one it
//  lands on is drawn across the card and answered with a tick — see
//  ``WalkShareLayout/target(center:translation:boxSize:canvas:others:)``.
//

import OpenHikesShared
import SwiftUI

struct WalkShareEditableBox: View {
    let widget: WalkShareWidget
    let model: WalkShareEditorModel
    let size: CGSize

    @GestureState private var translation: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1
    /// The box's size as drawn, which is what keeps it on the card.
    @State private var boxSize: CGSize = .zero

    /// The selected box's dashed outline: a little rounder than the card
    /// backing it surrounds, since it sits outside it.
    private static let outlineRadius: CGFloat = 22
    private static let outlineWidth: CGFloat = 1.5
    private static let outlineDash: [CGFloat] = [6, 4]

    var body: some View {
        let placement = model.layout[widget]
        let range = WalkShareWidgetPlacement.scaleRange
        let isSelected = model.selection == widget
        // A pinch on the picture resizes the selected box, from the model;
        // one on the box itself is this view's own.
        let pinch = magnification * (isSelected ? model.remotePinch ?? 1 : 1)
        let scale = min(max(placement.scale * pinch, range.lowerBound), range.upperBound)
        let isMoving = translation != .zero || magnification != 1
        let target = WalkShareLayout.target(
            center: placement.center,
            translation: translation,
            boxSize: boxSize,
            canvas: size,
            others: translation == .zero ? [] : model.frames(besides: widget)
        )

        ZStack(alignment: .topLeading) {
            WalkShareGuideLines(guides: target.guides, size: size)
            WalkShareBoxContent(
                widget: widget,
                card: model.card,
                layout: model.layout,
                metric: WalkShareMetrics.unit(for: size) * scale,
                canvas: size
            )
            .onGeometryChange(for: CGSize.self) { $0.size } action: { measured in
                boxSize = measured
                model.noteSize(measured, of: widget)
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Self.outlineRadius * WalkShareMetrics.unit(for: size) * scale)
                        .strokeBorder(.white, style: StrokeStyle(lineWidth: Self.outlineWidth, dash: Self.outlineDash))
                        .padding(-4)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(.rect)
            .gesture(drag.simultaneously(with: pinchGesture))
            .onTapGesture { model.selection = isSelected ? nil : widget }
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint("Shows this box’s options")
            .modifier(WalkShareBoxActions(widget: widget, model: model, boxSize: boxSize))
            .accessibilityIdentifier("walk-share-box-\(widget.rawValue)")
            .position(target.center)
        }
        .frame(width: size.width, height: size.height)
        // One tick as the box lands on a line, and none as it leaves.
        .sensoryFeedback(trigger: target.guides) { old, new in
            new.isEmpty || new == old ? nil : HapticMoment.snapped.feedback
        }
        // From the gesture's own state, which also ends when a gesture is
        // taken away rather than finished.
        .onChange(of: isMoving) { _, isMoving in model.noteArranging(isMoving) }
        // A box taken away mid-gesture, as the route box is when a map lands
        // under it, hears no end of it.
        .onDisappear { if isMoving { model.noteArranging(false) } }
    }

    /// Measured in the window rather than in the box: the box follows the
    /// finger, so a translation measured in its own coordinates chases itself
    /// and the box lands about halfway to where it was dragged.
    private var drag: some Gesture {
        DragGesture(coordinateSpace: .global)
            .updating($translation) { value, state, _ in state = value.translation }
            .onEnded { value in
                let moved = WalkShareLayout.target(
                    center: model.layout[widget].center,
                    translation: value.translation,
                    boxSize: boxSize,
                    canvas: size,
                    others: model.frames(besides: widget)
                )
                model.selection = widget
                model.place(widget, at: moved)
            }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .updating($magnification) { value, state, _ in state = value.magnification }
            .onEnded { value in
                model.selection = widget
                model.resize(widget, to: model.layout[widget].scale * value.magnification)
                // A box grown against an edge is drawn pulled back onto the
                // card; this stores where it was drawn. `boxSize` is already
                // the pinched size — it is measured every frame of the pinch —
                // so it is not multiplied by the magnification again.
                model.settleResize(of: widget, boxSize: boxSize)
            }
    }
}

/// The lines a dragged box is sitting on, drawn across the card.
private struct WalkShareGuideLines: View {
    let guides: WalkShareGuides
    let size: CGSize

    var body: some View {
        if let x = guides.vertical {
            Rectangle()
                .fill(.yellow)
                .frame(width: 1, height: size.height)
                .position(x: x, y: size.height / 2)
                .allowsHitTesting(false)
        }
        if let y = guides.horizontal {
            Rectangle()
                .fill(.yellow)
                .frame(width: size.width, height: 1)
                .position(x: size.width / 2, y: y)
                .allowsHitTesting(false)
        }
    }
}

/// The drag and the pinch as actions VoiceOver can take, which has neither:
/// each moves the box one step, selects it as a drag does, and says where it
/// ended up — the box's own value is its figures, and is left to them.
private struct WalkShareBoxActions: ViewModifier {
    let widget: WalkShareWidget
    let model: WalkShareEditorModel
    let boxSize: CGSize

    func body(content: Content) -> some View {
        content
            .accessibilityAction(named: "Move Up") { act { model.step(widget, .up, boxSize: boxSize) } }
            .accessibilityAction(named: "Move Down") { act { model.step(widget, .down, boxSize: boxSize) } }
            .accessibilityAction(named: "Move Left") { act { model.step(widget, .left, boxSize: boxSize) } }
            .accessibilityAction(named: "Move Right") { act { model.step(widget, .right, boxSize: boxSize) } }
            .accessibilityAction(named: "Center") { act { model.center(widget, boxSize: boxSize) } }
            .accessibilityAction(named: "Larger") { act { model.rescale(widget, larger: true, boxSize: boxSize) } }
            .accessibilityAction(named: "Smaller") { act { model.rescale(widget, larger: false, boxSize: boxSize) } }
            .accessibilityAction(named: "Hide") { model.setHidden(true, widget) }
    }

    private func act(_ change: () -> Void) {
        model.selection = widget
        change()
        AccessibilityNotification.Announcement(model.spokenPlacement(of: widget, boxSize: boxSize)).post()
    }
}

/// The picture under the boxes, which a drag pans and a pinch zooms, and a
/// tap uses to put the selected box's controls away.
///
/// With a box selected, a pinch anywhere on the picture resizes that box
/// instead: a box can be drawn smaller than two fingertips, and a pinch that
/// has to land on it cannot be made.
struct WalkShareEditablePhoto: View {
    let model: WalkShareEditorModel
    let size: CGSize

    /// Whether a gesture on the picture is under way, which ends when the
    /// gesture is taken away as well as when it finishes.
    @GestureState private var isActive = false

    var body: some View {
        WalkSharePictureLayer(
            picture: model.picture,
            frame: model.shownPhotoFrame,
            tint: model.card.tint,
            size: size
        )
        .contentShape(.rect)
        .gesture(panAndZoom)
        .onTapGesture { model.selection = nil }
        .onChange(of: isActive) { _, isActive in
            guard !isActive else { return }
            model.settlePinch()
            model.settlePicture()
        }
        // Taken away mid-gesture, by a turn of the phone, it hears no end.
        .onDisappear { model.endGestures() }
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Photo")
        .accessibilityHint("Hides the box options")
        // The pan and the zoom, for VoiceOver, one step at a time, and only
        // where the picture can be moved: a map and the plain card cannot.
        .accessibilityActions {
            if model.canFramePicture {
                Button("Zoom In") { model.zoomPhoto(in: true) }
                Button("Zoom Out") { model.zoomPhoto(in: false) }
                Button("Move Up") { model.stepPhoto(.up) }
                Button("Move Down") { model.stepPhoto(.down) }
                Button("Move Left") { model.stepPhoto(.left) }
                Button("Move Right") { model.stepPhoto(.right) }
            }
        }
        .accessibilityIdentifier("walk-share-picture")
    }

    /// One gesture of the two, so each change says how far the fingers have
    /// both moved and spread. In the window's coordinates, for the reason the
    /// box's drag is.
    private var panAndZoom: some Gesture {
        SimultaneousGesture(DragGesture(coordinateSpace: .global), MagnifyGesture())
            .updating($isActive) { _, state, _ in state = true }
            .onChanged { value in
                let magnification = value.second?.magnification ?? 1
                if model.selection != nil {
                    // Two fingers resize the box; one does nothing to it.
                    if value.second != nil { model.pinchSelection(by: magnification) }
                } else {
                    model.framePicture(movedBy: value.first?.translation ?? .zero, zoomedBy: magnification)
                }
            }
    }
}

/// The frost under the card backings, framed as the picture is at every
/// moment of a drag — see ``WalkShareFrostLayer``.
struct WalkShareEditableFrost: View {
    let model: WalkShareEditorModel
    let size: CGSize
    let patches: [WalkShareFrostPlacement]

    var body: some View {
        WalkShareFrostLayer(
            picture: model.picture,
            frame: model.shownPhotoFrame,
            tint: model.card.tint,
            size: size,
            patches: patches
        )
    }
}
