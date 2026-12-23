//
//  WatchGlancePublisher.swift
//  OpenHikesWatch
//
//  Writes the recording's glance into the watch's App Group and asks WidgetKit
//  for a redraw, when ``WatchGlanceReloadPolicy`` says one is worth spending.
//

import OpenHikesShared
import WidgetKit

@MainActor
final class WatchGlancePublisher {
    /// The last glance written, which the policy measures from. Read from the
    /// disk, because an app that died mid-walk left a recording there, and the
    /// idle glance of the next process has to read as a change of state.
    private var lastWritten = WatchGlanceStore.load()

    func publish(_ glance: WatchGlance) {
        guard WatchGlanceReloadPolicy.shouldReload(from: lastWritten, to: glance),
              WatchGlanceStore.save(glance) else { return }
        lastWritten = glance
        WidgetCenter.shared.reloadTimelines(ofKind: WatchGlanceStore.widgetKind)
    }
}
