//
//  WalkShareEditor.swift
//  OpenHikes
//
//  The share card being arranged: the card on black in the shape it will be
//  sent in, the pictures it can be drawn on in a strip beside it, and its
//  shape and its boxes in the bar.
//
//  The card is inset so that nothing the editor draws is on the picture: what
//  is inside its edge is exactly what is sent (``WalkShareImage``).
//

import Foundation
import OpenHikesData
import SwiftUI

struct WalkShareEditor: View {
    let model: WalkShareEditorModel
    /// The walk's own first.
    let photos: [HikePhoto]
    let store: HikePhotoStore

    var body: some View {
        GeometryReader { proxy in
            // The strip takes the short side of the window: along the bottom of
            // a wide one it would leave the card a sliver.
            let isWide = proxy.size.width > proxy.size.height
            let stack = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            stack {
                WalkShareStage(model: model)
                WalkSharePhotoStrip(model: model, photos: photos, store: store, isUpright: isWide)
            }
        }
        .background(.black)
        .navigationTitle("Share Hike")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        #endif
        .toolbar {
            ToolbarItem(placement: .principal) {
                WalkShareFormatPicker(model: model)
            }
            ToolbarItem(placement: .primaryAction) {
                WalkShareLayoutMenu(model: model)
            }
            ToolbarItem(placement: .confirmationAction) {
                WalkShareButton(model: model)
            }
        }
        .modifier(WalkShareLoadFailure(model: model))
    }
}

/// A modifier of its own, so the flag does not redraw the editor.
private struct WalkShareLoadFailure: ViewModifier {
    @Bindable var model: WalkShareEditorModel

    func body(content: Content) -> some View {
        content.alert("This photo couldn’t be opened.", isPresented: $model.loadFailed) {
            Button("OK", role: .cancel) { /* the alert's own dismissal */ }
        }
    }
}

/// The card centered on black, as large as its shape allows, with the
/// selected box's options beside that box.
private struct WalkShareStage: View {
    let model: WalkShareEditorModel

    private static let inset: CGFloat = 12
    /// Editor only: the picture that is sent has square corners.
    private static let cornerRadius: CGFloat = 10

    var body: some View {
        GeometryReader { proxy in
            let room = CGSize(
                width: max(0, proxy.size.width - Self.inset * 2),
                height: max(0, proxy.size.height - Self.inset * 2)
            )
            let card = model.layout.format.cardSize(fitting: room)
            let origin = CGPoint(x: (proxy.size.width - card.width) / 2, y: (proxy.size.height - card.height) / 2)
            ZStack {
                // A tap beside the card puts a box's options away.
                Color.black
                    .contentShape(.rect)
                    .onTapGesture { model.selection = nil }
                    .accessibilityHidden(true)
                if card.width > 0 {
                    WalkShareCanvas(size: card, icon: model.card.icon) {
                        WalkShareEditablePhoto(model: model, size: card)
                    } frost: { patches in
                        WalkShareEditableFrost(model: model, size: card, patches: patches)
                    } box: { widget in
                        WalkShareBoxSlot(widget: widget, model: model, size: card)
                    }
                    .clipShape(.rect(cornerRadius: Self.cornerRadius))
                    .animation(.snappy, value: card)
                }
                WalkShareControlsPlacement(model: model, cardOrigin: origin, stage: proxy.size)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onChange(of: card, initial: true) { _, card in model.setCanvasSize(card) }
        }
    }
}

/// A box on the card, or nothing. A view of its own, so a box coming or going
/// redraws its slot and not the card.
private struct WalkShareBoxSlot: View {
    let widget: WalkShareWidget
    let model: WalkShareEditorModel
    let size: CGSize

    var body: some View {
        if model.isShown(widget) {
            WalkShareEditableBox(widget: widget, model: model, size: size)
        }
    }
}

/// The selected box's options, beside it
/// (``WalkShareLayout/controlsCenter(beside:barSize:stage:)``), and away
/// while the box is being moved.
private struct WalkShareControlsPlacement: View {
    let model: WalkShareEditorModel
    /// In the stage.
    let cardOrigin: CGPoint
    let stage: CGSize

    @State private var barSize: CGSize = .zero

    private static let fadeSeconds = 0.15

    var body: some View {
        ZStack {
            if let widget = model.selection, !model.isArranging, let frame = model.drawnFrame(of: widget) {
                let center = WalkShareLayout.controlsCenter(
                    beside: frame.offsetBy(dx: cardOrigin.x, dy: cardOrigin.y),
                    barSize: barSize,
                    stage: stage
                )
                WalkShareBoxControls(model: model, widget: widget)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { barSize = $0 }
                    // Not until it has been measured: a bar placed for no size
                    // is half a bar away from where it belongs.
                    .opacity(barSize == .zero ? 0 : 1)
                    .position(center)
                    .transition(.opacity)
            }
        }
        .frame(width: stage.width, height: stage.height)
        .animation(.easeOut(duration: Self.fadeSeconds), value: model.selection)
        .animation(.easeOut(duration: Self.fadeSeconds), value: model.isArranging)
    }
}
