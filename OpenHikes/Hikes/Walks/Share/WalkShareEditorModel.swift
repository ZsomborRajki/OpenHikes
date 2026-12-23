//
//  WalkShareEditorModel.swift
//  OpenHikes
//
//  What the share card editor has settled: the picture and its framing, the
//  card's shape, and where each box was let go.
//
//  A drag moves a box through the gesture's own state and writes here once,
//  when the finger lifts, so only the box re-renders. Two gestures write as
//  they go, because something other than the view under the finger follows
//  them: the picture being moved (``livePhotoFrame``) and a pinch on it that
//  resizes the selected box (``remotePinch``). Only leaf views read either.
//

import Foundation
import Observation
import SwiftUI
import UIKit

@Observable
final class WalkShareEditorModel {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor: see ``LocationManager``'s deinit.
    nonisolated deinit { /* intentionally empty */ }

    let card: WalkShareCard
    private(set) var layout: WalkShareLayout

    /// `nil` until the first picture lands: the card is then drawn on the
    /// hike's color.
    private(set) var picture: WalkSharePicture?
    private(set) var pictureSource: WalkSharePictureSource?
    /// The choice still on its way.
    private(set) var loadingSource: WalkSharePictureSource?
    /// A picture the hiker chose could not be opened.
    var loadFailed = false

    private(set) var photoFrame = WalkSharePhotoFrame()
    /// The picture's framing while a finger is moving it, for the picture and
    /// the frost over it.
    private(set) var livePhotoFrame: WalkSharePhotoFrame?
    var selection: WalkShareWidget?
    /// How far a pinch on the picture has resized the selected box so far.
    private(set) var remotePinch: CGFloat?
    /// A box is being dragged or pinched, which puts its controls away: they
    /// stand beside it, and would be left behind.
    private(set) var isArranging = false
    /// In points, as the editor shows it.
    private(set) var canvasSize: CGSize = .zero
    /// Each box's size as drawn, measured by the box itself.
    private(set) var boxSizes: [WalkShareWidget: CGSize] = [:]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let mapRenderer: WalkShareMapRendering?
    /// Which choice of picture is the latest. A picture that lands after a
    /// newer choice was made is dropped.
    @ObservationIgnored private var pictureGeneration = 0
    /// The shape the map on its way is drawn for, while one is.
    @ObservationIgnored private var pendingMapFormat: WalkShareFormat?
    /// See ``openOnFirstPicture(_:load:)``. Readable so a suite can wait on it.
    @ObservationIgnored private(set) var opening: Task<Void, Never>?

    /// - Parameter mapRenderer: `nil` for a launch that asks for no map, and
    ///   gets the trail on the hike's color.
    init(card: WalkShareCard, defaults: UserDefaults, mapRenderer: WalkShareMapRendering? = nil) {
        self.card = card
        self.defaults = defaults
        self.mapRenderer = mapRenderer
        layout = WalkShareLayout.remembered(in: defaults)
        // The first card opens with the figures selected, which is how a hiker
        // learns that the boxes are theirs to change.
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

    /// Whether `widget` has anything to draw on this card.
    func isAvailable(_ widget: WalkShareWidget) -> Bool {
        switch widget {
        case .stats: true
        // A map draws the trail itself.
        case .route: !card.shape.trail.isEmpty && picture?.isMap != true
        case .elevation: !card.elevation.isEmpty
        }
    }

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

    /// Puts every box back where a first card has it, in the card's shape.
    func resetLayout() {
        selection = nil
        update { $0 = $0.reset }
    }

    // MARK: - The boxes

    func place(_ widget: WalkShareWidget, at target: WalkShareTarget) {
        update { $0[widget].center = target.stored }
    }

    /// In the card's points.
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

    func noteSize(_ size: CGSize, of widget: WalkShareWidget) {
        guard boxSizes[widget] != size else { return }
        boxSizes[widget] = size
    }

    func noteArranging(_ isArranging: Bool) {
        guard self.isArranging != isArranging else { return }
        self.isArranging = isArranging
    }

    /// In the card's points, or `nil` for a box that is not drawn or not
    /// measured yet.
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

    /// The other boxes on the card, which a dragged `widget` lines up with.
    func frames(besides widget: WalkShareWidget) -> [CGRect] {
        WalkShareWidget.allCases.filter { $0 != widget }.compactMap(drawnFrame(of:))
    }

    // MARK: - A pinch on the picture, with a box selected

    func pinchSelection(by magnification: CGFloat) {
        guard selection != nil else { return }
        remotePinch = magnification
        noteArranging(true)
    }

    /// The fingers lifted: the selected box keeps its size, pulled back onto
    /// the card where it grew past a margin.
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

    /// Stores where `widget` is drawn now that it is `boxSize` points. An axis
    /// held against a margin keeps that, which holds at any size.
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

    var shownPhotoFrame: WalkSharePhotoFrame { livePhotoFrame ?? photoFrame }

    /// A map cannot be moved: see ``WalkSharePicture/isMap``.
    var canFramePicture: Bool { picture.map { !$0.isMap } ?? false }

    func setPhotoFrame(_ frame: WalkSharePhotoFrame) {
        photoFrame = clamped(frame)
    }

    func framePicture(movedBy translation: CGSize, zoomedBy magnification: CGFloat) {
        guard canFramePicture, canvasSize.width > 0, canvasSize.height > 0 else { return }
        var moved = photoFrame
        moved.zoom *= magnification
        moved.offset.dx += translation.width / canvasSize.width
        moved.offset.dy += translation.height / canvasSize.height
        livePhotoFrame = clamped(moved)
    }

    func settlePicture() {
        guard let live = livePhotoFrame else { return }
        photoFrame = live
        livePhotoFrame = nil
    }

    /// Ends whatever gesture was under way as its fingers lifting would, for a
    /// view taken away mid-gesture, which hears no end of it: a box that goes
    /// when a map lands, or the editor on a rotation. Left as it was, the card
    /// would draw a framing that is not the one sent.
    func endGestures() {
        settlePinch()
        settlePicture()
        noteArranging(false)
    }

    /// *Up* shows more of what is below, as dragging it up would.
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

    /// Puts the card on the picture `load` gives, once it has. The card keeps
    /// the one it has until then, and a newer choice drops this one.
    ///
    /// - Parameter reportsFailure: false for the picture a card opens on, which
    ///   the hiker did not ask for.
    func show(
        _ source: WalkSharePictureSource,
        reportsFailure: Bool = true,
        load: () async -> PhotoImage?
    ) async {
        await show(source, mapFormat: nil, reportsFailure: reportsFailure, load: load)
    }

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
            // The card keeps the picture it had, which can be a map of a shape
            // changed while this was loading.
            if mapFormat == nil { await redrawMapIfShown() }
            return
        }
        picture = loaded
        pictureSource = source
        livePhotoFrame = nil
        photoFrame = clamped(WalkSharePhotoFrame())
        if selection == .route, !isShown(.route) { selection = nil }
    }

    /// Puts a new card on its first picture: `first`, the walk's own first
    /// photograph, or the map where there is none or it cannot be opened.
    ///
    /// In a task of the card's own, because a rotation cancels the view's: a
    /// first picture canceled half way leaves the card on neither.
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

    func close() {
        opening?.cancel()
    }

    /// Apple's map where it can be had, and the trail on the hike's color where
    /// not.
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

    /// A map is drawn to the card's shape, so it is drawn again when the shape
    /// changes.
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

    /// Whether the card is measured, and not on a map drawn for another shape,
    /// which would be cut, its maker's mark with it.
    var isReadyToShare: Bool {
        guard canvasSize != .zero else { return false }
        guard let mapFormat = picture?.mapFormat else { return true }
        return mapFormat == layout.format
    }

    var shareImage: WalkShareImage {
        WalkShareImage(
            card: card,
            picture: picture,
            layout: shownLayout,
            photoFrame: photoFrame,
            canvas: canvasSize
        )
    }

    /// Without the boxes that have nothing to draw on this card.
    private var shownLayout: WalkShareLayout {
        var shown = layout
        for widget in WalkShareWidget.allCases where !isAvailable(widget) {
            shown.hidden.insert(widget)
        }
        return shown
    }

    /// Every change is remembered as it is made, so an abandoned card still
    /// teaches the next one.
    private func update(_ change: (inout WalkShareLayout) -> Void) {
        var changed = layout
        change(&changed)
        guard changed != layout else { return }
        layout = changed
        changed.remember(in: defaults)
    }
}
