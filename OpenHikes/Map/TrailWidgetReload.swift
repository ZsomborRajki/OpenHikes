//
//  TrailWidgetReload.swift
//  OpenHikes
//
//  A recording outranks a followed trail on every surface (*The app* in
//  `AGENTS.md`), and this is where the trail feed gives way on the widget.
//

import Foundation
import OpenHikesShared
import WidgetKit

/// Asks for a trail-widget redraw unless a live recording owns the widget.
///
/// While a recording payload exists ``TrailWidgetEntry`` ignores the stored
/// trail, so a redraw would draw the same picture and spend WidgetKit's daily
/// budget on it. Only the redraw is skipped: the snapshot is still written, and
/// the reload at the end of the recording finds it current.
///
/// WidgetKit reloads a kind, never one placed widget, so a new selection also
/// redraws the widgets pinned to other trails.
///
/// The sink is injected because `WidgetCenter` reports nothing a suite could
/// assert on.
nonisolated struct TrailWidgetReload: Sendable {
    /// What a *granted* request does. Only tests supply one.
    typealias Reload = @Sendable () -> Void

    /// The one the app uses, and the default every production call site takes.
    static let system = Self()

    private let reload: Reload

    init(reload: @escaping Reload = {
        WidgetCenter.shared.reloadTrailWidgets()
    }) {
        self.reload = reload
    }

    /// - Returns: Whether the redraw was asked for.
    @discardableResult func requestUnlessRecording() -> Bool {
        assertOffMainThread(
            "Reading the recording snapshot must stay off the main thread"
        )
        guard SharedStore.loadRecording() == nil else { return false }
        reload()
        return true
    }
}

extension WidgetCenter {
    /// Asks for a redraw of every widget that draws the trail or the
    /// recording payload: ``TrailWidgetKind/all``.
    ///
    /// WidgetKit reloads by kind, and a call that named only one of them would
    /// leave the other showing what it showed before.
    nonisolated func reloadTrailWidgets() {
        for kind in TrailWidgetKind.all {
            reloadTimelines(ofKind: kind)
        }
    }
}
