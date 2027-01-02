//
//  WatchRootView.swift
//  OpenHikesWatch
//
//  The two things this app does, side by side: follow a trail the phone sent,
//  and record a walk. Tabs, because a hiker records with no trail as often as
//  with one.
//
//  This body reads nothing of the model, so nothing in the model re-runs it.
//  Its own `@State` changes only when the hiker navigates.
//
//  A trail is pushed as a value and not by a closure, so that a launch can open
//  one without a tap: see ``WatchLaunchEnvironment``.
//

import OpenHikesShared
import SwiftUI

/// One trail, as somewhere to navigate to. With its name, because the screen
/// shows a title before it has the trail.
struct WatchTrailDestination: Hashable {
    let hikeID: UUID
    let name: String
    /// Only ever `true` from a seeded launch.
    var showsFigures = false
}

struct WatchRootView: View {
    enum Tab: Hashable {
        case trail
        case record
    }

    // periphery:ignore - read only as `$tab`, the `TabView` selection.
    @State private var tab: Tab
    // periphery:ignore - read only as `$trailPath`, the `NavigationStack` path.
    @State private var trailPath: [WatchTrailDestination]

    /// - Parameter screen: read once, here, and never stored, so that nothing
    ///   in the body depends on it.
    init(screen: WatchLaunchEnvironment.Screen = .trails) {
        _tab = State(initialValue: screen == .record ? .record : .trail)
        _trailPath = State(initialValue: Self.initialPath(for: screen))
    }

    var body: some View {
        TabView(selection: $tab) {
            SwiftUI.Tab(
                "Trail",
                systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                value: Tab.trail
            ) {
                NavigationStack(path: $trailPath) {
                    TrailListView(tab: $tab)
                        .navigationDestination(for: WatchTrailDestination.self) { destination in
                            TrailMapScreen(
                                hikeID: destination.hikeID,
                                name: destination.name,
                                initiallyShowingFigures: destination.showsFigures
                            )
                        }
                }
            }
            SwiftUI.Tab("Record", systemImage: "record.circle", value: Tab.record) {
                NavigationStack {
                    WatchRecordingView()
                }
            }
        }
        .tabViewStyle(.verticalPage)
        // Over every screen, because a junction comes whichever is up. A sheet
        // covers it and needs a banner of its own. A view of its own, so the
        // cue's read is not this body's.
        .overlay(alignment: .top) { JunctionCueBanner() }
        .background { RecordingHaptics() }
        // The complication's tap. It shows the tab and presses nothing on it.
        .onOpenURL { url in
            guard TrailWidgetDeepLink.destination(from: url) == .recording else { return }
            // An open trail goes: its figures are a sheet, which would cover
            // the tab.
            trailPath = []
            tab = .record
        }
    }

    /// The stack a launch starts with: empty for every real one.
    private static func initialPath(
        for screen: WatchLaunchEnvironment.Screen
    ) -> [WatchTrailDestination] {
        #if DEBUG
        switch screen {
        case .map, .figures:
            return [
                WatchTrailDestination(
                    hikeID: SeededWatchFixture.openTrail.id,
                    name: SeededWatchFixture.openTrail.name,
                    showsFigures: screen == .figures
                ),
            ]
        case .trails, .record:
            return []
        }
        #else
        return []
        #endif
    }
}
