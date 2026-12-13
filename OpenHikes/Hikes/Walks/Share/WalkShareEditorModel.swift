//
//  WalkShareEditorModel.swift
//  OpenHikes
//
//  What the share card editor has settled: the picture the card is on and how
//  it is framed, the card's shape, where each box was let go, which are
//  shown, which is selected.
//
//  A finger dragging a box moves it through the gesture's own state, inside
//  the one view being moved, and writes here once when it lifts — so a drag
//  re-renders the box under the finger and nothing else, and the toolbar's
//  share item is rebuilt once per gesture rather than once per frame. Two
//  gestures do write here as they go, because something other than the view
//  under the finger has to follow them: the picture being moved, which the
//  frost under a box's card backing moves with (``livePhotoFrame``), and a
//  pinch on the picture that resizes the selected box (``remotePinch``). Each
//  is read only by the leaf views that draw it.
//

import Foundation
import Observation
import SwiftUI
import UIKit

@Observable
final class WalkShareEditorModel {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    let card: WalkShareCard
    private(set) var layout: WalkShareLayout

    /// What the card is drawn on, or `nil` until the first picture lands,
    /// when it is drawn on the hike's colour.
    private(set) var picture: WalkSharePicture?
    /// Where ``picture`` came from, which the strip marks as chosen.
    private(set) var pictureSource: WalkSharePictureSource?
    /// The choice still on its way, which the strip turns a spinner on.
    private(set) var loadingSource: WalkSharePictureSource?
    /// A picture the hiker chose could not be opened.
    var loadFailed = false

    private(set) var photoFrame = WalkSharePhotoFrame()
    /// The picture's framing while a finger is moving it, which the picture
    /// and the frost over it both draw.
    private(set) var livePhotoFrame: WalkSharePhotoFrame?
    /// The box whose controls are showing, if any.
    var selection: WalkShareWidget?
    /// How far a pinch on the picture has resized the selected box so far.
    private(set) var remotePinch: CGFloat?
    /// A box is being dragged or pinched, which puts its controls away until
    /// it is let go: they stand beside the box, and would be left behind.
    private(set) var isArranging = false
    /// The card's size in points: the editor's, which the export renders at
    /// a larger pixel scale.
    private(set) var canvasSize: CGSize = .zero
    /// Each box's size as drawn, measured by the box itself. What lines a
    /// dragged box up with the others, and stands the controls beside the
    /// selected one.
    private(set) var boxSizes: [WalkShareWidget: CGSize] = [:]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let mapRenderer: WalkShareMapRendering?
    /// Which choice of picture is the latest. A picture that lands after a
    /// newer choice was made is dropped.
    @ObservationIgnored private var pictureGeneration = 0
    /// The shape the map on its way is drawn for, while one is. The map on
    /// the card says its own (``WalkSharePicture/mapFormat``).
    @ObservationIgnored private var pendingMapFormat: WalkShareFormat?
    /// The card being put on its first picture, once asked — see
    /// ``openOnFirstPicture(_:load:)``. Readable so a suite can wait on it.
    @ObservationIgnored private(set) var opening: Task<Void, Never>?

    /// - Parameter mapRenderer: what draws the map under the trail, or `nil`
    ///   for a launch that asks for none and gets the trail on the hike's
    ///   colour — see ``WalkShareMap/forThisLaunch()``.
    init(card: WalkShareCard, defaults: UserDefaults, mapRenderer: WalkShareMapRendering? = nil) {
        self.card = card
        self.defaults = defaults
        self.mapRenderer = mapRenderer
        layout = WalkShareLayout.remembered(in: defaults)
        // The first card opens with the figures selected, which is the one
        // way a hiker learns that the boxes are theirs to change: the
        // outline says it can be moved, and the bar beside it what else.
        if !WalkShareLayout.isRemembered(in: defaults) {
            selection = .stats
        }
    }

    func setCanvasSize(_ size: CGSize) {
        guard size != canvasSize, size.width > 0, size.height > 0 else { return }
        canvasSize = size
        photoFrame = clamped(photoFrame)
    }

    // MARK: - What is on the card

    /// Whether `widget` has anything to draw on this card: a trail for the
    /// route, heights for the profile.
    func isAvailable(_ widget: WalkShareWidget) -> Bool {
        switch widget {
        case .stats: true
        // A map draws the trail itself, where it runs.
        case .route: !card.shape.trail.isEmpty && picture?.isMap != true
        case .elevation: !card.elevation.isEmpty
        }
    }

    /// Whether `widget` is drawn: it has something to draw, and the hiker
    /// has not taken it off.
    func isShown(_ widget: WalkShareWidget) -> Bool {
        isAvailable(widget) && !layout.hidden.contains(widget)
    }

    func setHidden(_ isHidden: Bool, _ widget: WalkShareWidget) {
        update { layout in
            if isHidden {
                layout.hidden.insert(widget)
            } else {
                layout.hidden.remove(widget)
            }
        }
        if isHidden, selection == widget { selection = nil }
    }

    func setFormat(_ format: WalkShareFormat) {
        update { $0.format = format }
    }

    /// Puts every box back where a first card has it, in the shape the card
    /// is in now.
    func resetLayout() {
        selection = nil
        update { $0 = $0.reset }
    }

    // MARK: - The boxes

    /// Lets `widget` go at `target`, as the box that was dragged worked it
    /// out: clamped, snapped, and held against a margin where it reached one.
    func place(_ widget: WalkShareWidget, at target: WalkShareTarget) {
        update { $0[widget].center = target.stored }
    }

    /// Lets `widget` go at `center`, in the card's points.
    func place(_ widget: WalkShareWidget, at center: CGPoint) {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return }
        update { layout in
            layout[widget].center = CGPoint(x: center.x / canvasSize.width, y: center.y / canvasSize.height)
        }
    }

    func resize(_ widget: WalkShareWidget, to scale: Double) {
        let range = WalkShareWidgetPlacement.scaleRange
        update { $0[widget].scale = min(max(scale, range.lowerBound), range.upperBound) }
    }

    func setStyle(_ style: WalkShareBoxStyle, of widget: WalkShareWidget) {
        update { layout in
            switch widget {
            case .stats: layout.statsStyle = style
            case .route: layout.routeStyle = style
            case .elevation: layout.elevationStyle = style
            }
        }
    }

    func setLineColor(_ color: WalkShareLineColor) {
        update { $0.lineColor = color }
    }

    func toggle(_ stat: WalkShareStat) {
        update { $0 = $0.toggling(stat) }
    }

    func setShowsDate(_ showsDate: Bool) {
        update { $0.showsDate = showsDate }
    }

    /// A box's size as it is drawn now, which only the box can measure.
    func noteSize(_ size: CGSize, of widget: WalkShareWidget) {
        guard boxSizes[widget] != size else { return }
        boxSizes[widget] = size
    }

    /// A box began to be dragged or pinched, or was let go.
    func noteArranging(_ isArranging: Bool) {
        guard self.isArranging != isArranging else { return }
        self.isArranging = isArranging
    }

    /// Where `widget` is drawn on the card, in the card's points, or `nil`
    /// for a box that is not drawn or has not been measured yet.
    func drawnFrame(of widget: WalkShareWidget) -> CGRect? {
        guard isShown(widget), let size = boxSizes[widget], canvasSize.width > 0 else { return nil }
        let center = WalkShareLayout.drawnCenter(of: layout[widget].center, boxSize: size, canvas: canvasSize)
        return CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// The other boxes on the card, as drawn: what a dragged `widget` lines
    /// up with.
    func frames(besides widget: WalkShareWidget) -> [CGRect] {
        WalkShareWidget.allCases.filter { $0 != widget }.compactMap(drawnFrame(of:))
    }

    // MARK: - A pinch on the picture, with a box selected

    /// The pinch so far. The selected box draws itself this much larger.
    func pinchSelection(by magnification: CGFloat) {
        guard selection != nil else { return }
        remotePinch = magnification
        noteArranging(true)
    }

    /// The fingers lifted: the selected box keeps the size it was pinched
    /// to, pulled back onto the card where it grew past a margin.
    func settlePinch() {
        defer {
            remotePinch = nil
            noteArranging(false)
        }
        guard let widget = selection, let factor = remotePinch else { return }
        resize(widget, to: layout[widget].scale * factor)
        if let size = boxSizes[widget] {
            settleResize(of: widget, boxSize: size)
        }
    }

    /// Stores where `widget` is drawn now that it is `boxSize` points, so a
    /// box grown against a margin stays where it was pulled back to. An axis
    /// the box is held against a margin on keeps that, which holds at any
    /// size.
    func settleResize(of widget: WalkShareWidget, boxSize: CGSize) {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return }
        let stored = layout[widget].center
        let drawn = WalkShareLayout.drawnCenter(of: stored, boxSize: boxSize, canvas: canvasSize)
        update { layout in
            layout[widget].center = CGPoint(
                x: stored.x <= 0 || stored.x >= 1 ? stored.x : drawn.x / canvasSize.width,
                y: stored.y <= 0 || stored.y >= 1 ? stored.y : drawn.y / canvasSize.height
            )
        }
    }

    // MARK: - The picture

    /// The framing the picture is drawn at: the finger's, while one is
    /// moving it.
    var shownPhotoFrame: WalkSharePhotoFrame { livePhotoFrame ?? photoFrame }

    /// Whether the picture can be moved and zoomed under the card. A map
    /// cannot — see ``WalkSharePicture/isMap``.
    var canFramePicture: Bool { picture.map { !$0.isMap } ?? false }

    func setPhotoFrame(_ frame: WalkSharePhotoFrame) {
        photoFrame = clamped(frame)
    }

    /// The picture moved and zoomed by a gesture still under way.
    func framePicture(movedBy translation: CGSize, zoomedBy magnification: CGFloat) {
        guard canFramePicture, canvasSize.width > 0, canvasSize.height > 0 else { return }
        var moved = photoFrame
        moved.zoom *= magnification
        moved.offset.dx += translation.width / canvasSize.width
        moved.offset.dy += translation.height / canvasSize.height
        livePhotoFrame = clamped(moved)
    }

    /// The gesture ended: the picture stays where it was left.
    func settlePicture() {
        guard let live = livePhotoFrame else { return }
        photoFrame = live
        livePhotoFrame = nil
    }

    /// Ends whatever gesture was under way as its fingers lifting would: the
    /// picture where it was moved, the selected box at the size it was
    /// pinched to, and nothing being arranged.
    ///
    /// For a view taken away mid-gesture, which hears no end of it: a box
    /// that goes when a map lands under it, or the whole editor turned with
    /// the phone, which presents it again on this model. Left as it was, the
    /// card drew a framing that is not the one sent, and no box showed its
    /// options again.
    func endGestures() {
        settlePinch()
        settlePicture()
        noteArranging(false)
    }

    /// The photograph moved one step under the card. *Up* shows more of what
    /// is below, as dragging it up would.
    func stepPhoto(_ step: WalkShareStep) {
        guard canFramePicture else { return }
        var frame = photoFrame
        frame.offset.dx += step.direction.dx * WalkShareLayout.stepFraction
        frame.offset.dy += step.direction.dy * WalkShareLayout.stepFraction
        setPhotoFrame(frame)
    }

    func zoomPhoto(in zoomIn: Bool) {
        guard canFramePicture else { return }
        var frame = photoFrame
        let step = CGFloat(WalkShareLayout.scaleStep)
        frame.zoom = zoomIn ? frame.zoom * step : frame.zoom / step
        setPhotoFrame(frame)
    }

    private func clamped(_ frame: WalkSharePhotoFrame) -> WalkSharePhotoFrame {
        guard let picture else { return WalkSharePhotoFrame() }
        return frame.clamped(image: picture.image.size, canvas: canvasSize)
    }

    /// Puts the card on the picture `load` gives, once it has.
    ///
    /// The card keeps the picture it has until the new one lands, so a slow
    /// choice (a library photo still in iCloud) is a spinner on the strip and
    /// never an empty card. A choice made while another is still loading
    /// replaces it: the earlier picture is dropped when it lands.
    ///
    /// - Parameter reportsFailure: false for a picture the hiker did not ask
    ///   for, the one a card opens on. A card that could not open its first
    ///   picture stands on the hike's colour, and says nothing.
    func show(
        _ source: WalkSharePictureSource,
        reportsFailure: Bool = true,
        load: () async -> PhotoImage?
    ) async {
        await show(source, mapFormat: nil, reportsFailure: reportsFailure, load: load)
    }

    /// ``show(_:reportsFailure:load:)``, with the shape a map is drawn for.
    private func show(
        _ source: WalkSharePictureSource,
        mapFormat: WalkShareFormat?,
        reportsFailure: Bool,
        load: () async -> PhotoImage?
    ) async {
        pictureGeneration += 1
        let generation = pictureGeneration
        loadingSource = source
        pendingMapFormat = mapFormat
        var loaded: WalkSharePicture?
        if let image = await load() {
            loaded = await WalkSharePicture.make(from: image, mapFormat: mapFormat)
        }
        guard generation == pictureGeneration else { return }
        loadingSource = nil
        pendingMapFormat = nil
        guard let loaded else {
            if reportsFailure { loadFailed = true }
            // The card keeps the picture it had, and that can be a map of a
            // shape changed while this was loading, which the change left
            // alone as an older choice.
            if mapFormat == nil { await redrawMapIfShown() }
            return
        }
        picture = loaded
        pictureSource = source
        livePhotoFrame = nil
        photoFrame = clamped(WalkSharePhotoFrame())
        // A map draws the trail, so the route box and its controls go.
        if selection == .route, !isShown(.route) { selection = nil }
    }

    /// Puts a new card on its first picture: `first`, the walk's own first
    /// photograph, where it can be opened, and the map where there is none
    /// or it cannot.
    ///
    /// Once for a card, and in a task of the card's own rather than the
    /// view's. A turn of the phone presents the flow again on this editor
    /// and cancels the work of the one it replaced, and a first picture
    /// cancelled half way left the card on neither: the photo came back as
    /// none, the map was not asked for by work that had been cancelled, and
    /// the flow presented again had found the photo still on its way.
    func openOnFirstPicture(
        _ first: WalkSharePictureSource?,
        load: @escaping @MainActor () async -> PhotoImage?
    ) {
        guard opening == nil, pictureSource == nil, loadingSource == nil else { return }
        opening = Task {
            if let first {
                await show(first, reportsFailure: false, load: load)
            }
            // A choice the hiker made meanwhile is the card's picture.
            guard pictureSource == nil, loadingSource == nil, !Task.isCancelled else { return }
            await showMap()
        }
    }

    /// The card was closed: what it was opening on lands nowhere.
    func close() {
        opening?.cancel()
    }

    /// Puts the card on the trail's map, in the card's shape: Apple's map
    /// where it can be had, and the trail on the hike's colour where not.
    func showMap() async {
        let request = WalkShareMapRequest(
            track: card.track,
            shape: card.shape,
            format: layout.format,
            tint: UIColor(card.tint)
        )
        let renderer = mapRenderer
        await show(.map, mapFormat: request.format, reportsFailure: true) {
            if let map = await renderer?(request) { return map }
            return await WalkShareMap.poster(request)
        }
    }

    /// A map is drawn to the card's shape, so a card on one, or waiting for
    /// one, draws it again when the shape changes. Any other picture only
    /// shows a different part of itself.
    func redrawMapIfShown() async {
        let format = layout.format
        if loadingSource == .map {
            guard pendingMapFormat != format else { return }
        } else {
            // A different picture already on its way is the newer choice.
            guard loadingSource == nil, let shown = picture?.mapFormat, shown != format else { return }
        }
        await showMap()
    }

    /// Whether the card can be sent as it stands: measured, and not on a map
    /// drawn for another shape, which would be cut, its maker's mark with
    /// it. A card in that state has a map of its own shape on the way.
    var isReadyToShare: Bool {
        guard canvasSize != .zero else { return false }
        guard let mapFormat = picture?.mapFormat else { return true }
        return mapFormat == layout.format
    }

    /// The card as it stands, for the share sheet.
    var shareImage: WalkShareImage {
        WalkShareImage(
            card: card,
            picture: picture,
            layout: shownLayout,
            photoFrame: photoFrame,
            canvas: canvasSize
        )
    }

    /// The layout with the boxes that have nothing to draw on this card
    /// taken off it, which is what the export draws from.
    private var shownLayout: WalkShareLayout {
        var shown = layout
        for widget in WalkShareWidget.allCases where !isAvailable(widget) {
            shown.hidden.insert(widget)
        }
        return shown
    }

    /// Every change to the layout is remembered as it is made, so the card
    /// the hiker abandons still teaches the next one where they like things.
    private func update(_ change: (inout WalkShareLayout) -> Void) {
        var changed = layout
        change(&changed)
        guard changed != layout else { return }
        layout = changed
        changed.remember(in: defaults)
    }
}
