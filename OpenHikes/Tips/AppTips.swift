//
//  AppTips.swift
//  OpenHikes
//
//  The first-run tips: the three queues they wait in, how a launch loads them,
//  and what retires each one.
//
//  Each queue is an ordered `TipGroup`, so a screen never shows two tips at
//  once. ``OfflineMapsTip`` is the only tip *Map Modes* shows, so it needs no
//  queue.
//
//  The two tips about making a hike are for a new hiker, which
//  ``CreationTipsAudience`` decides. For anybody else they are retired, not
//  merely left undrawn: an ordered group keeps offering the first tip nobody
//  has retired, and would never reach the *Community* tab's.
//
//  The store is TipKit's default, in the app's container and not the App
//  Group: a lock held at suspension is fatal in a shared container
//  (`0xdead10cc`). It is not synced.
//

import Foundation
import Observation
import os
import SwiftUI
import TipKit

@Observable
final class AppTips {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Tips")

    /// Whether this hiker began their first hike from the map's pill: see
    /// ``CreationTipsAudience``. A TipKit parameter, so it is kept in the
    /// store the tips are.
    ///
    /// Spelled out as `@Parameter` would write it, because the macro cannot be
    /// used in a class: its initializer names `Self`. TipKit keys it by the
    /// value's type, the host type and the name, so renaming either loses the
    /// answer it holds. `FirstRunTipsTests` reads its id, which is why it is
    /// not `private`.
    private(set) static var isNewHiker = Tips.Parameter(AppTips.self, "+isNewHiker", false)

    /// The main screen's: *Record a Hike*, *Make a Trail*, the *Community*
    /// tab, then its *Search this area* pill.
    let main: TipGroup
    /// The recording screen's: *Add Place*, then *Places Nearby* beside it.
    let recording: TipGroup
    /// The trail maker's two, in its route list — see ``TrailDraftTips``.
    let maker: TipGroup
    /// Who the two tips about making a hike are for, which the map's cards
    /// wait on.
    private(set) var creationAudience: CreationTipsAudience

    /// Built only after TipKit is configured — see ``forThisLaunch(startupIssue:)``.
    private init() {
        main = TipGroup(.ordered) {
            RecordHikeTip()
            MakeTrailTip()
            CommunityTabTip()
            SearchThisAreaTip()
        }
        recording = TipGroup(.ordered) {
            AddPlaceTip()
            PlacesNearbyTip()
        }
        maker = TipGroup(.ordered) {
            MakerMapStopsTip()
            MakerRouteChoiceTip()
        }
        creationAudience = CreationTipsAudience(isNewHiker: Self.isNewHiker.wrappedValue)
    }

    /// Loads TipKit for this launch, or returns `nil` for a launch that shows
    /// no tips. Once per process and before any view exists: TipKit has to be
    /// configured before a tip is drawn, and configuring it twice is an error.
    static func forThisLaunch(startupIssue: StorageStartupIssue?) -> AppTips? {
        let location: Tips.ConfigurationOption.DatastoreLocation
        switch TipLaunch(
            isHostingTests: AppLaunchEnvironment.isHostingTests,
            isUITesting: AppLaunchEnvironment.isUITesting,
            showsTips: AppLaunchEnvironment.launch.showsTips,
            storeFailed: startupIssue != nil
        ) {
        case .fresh:
            guard let directory = AppLaunchEnvironment.tipDatastoreDirectory() else { return nil }
            location = .url(directory)
        case .live:
            location = .applicationDefault
        case .off:
            return nil
        }
        do {
            try Tips.configure([.displayFrequency(.immediate), .datastoreLocation(location)])
        } catch {
            logger.error("TipKit did not load: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        return AppTips()
    }

    /// Hears whether the hiker's list holds a hike, and retires the two tips
    /// about making one when that says this is an existing hiker.
    func libraryDidLoad(holdsAHike: Bool) {
        var audience = creationAudience
        let retires = audience.libraryDidLoad(holdsAHike: holdsAHike)
        // Assigned whole, so a report that changes nothing is a write the map
        // never hears.
        creationAudience = audience
        guard retires else { return }
        used(RecordHikeTip())
        used(MakeTrailTip())
    }

    /// Retires `tip`, one of the two about the pill's buttons, because its
    /// button has just been tapped. On an empty list it also keeps, for good,
    /// that this is a new hiker. See ``CreationTipsAudience/pillUsed()``.
    func pillUsed(retiring tip: some Tip) {
        var audience = creationAudience
        if audience.pillUsed() {
            Self.isNewHiker.wrappedValue = true
        }
        creationAudience = audience
        used(tip)
    }

    /// Retires `tip` for good, because the hiker has done what it is about.
    func used(_ tip: some Tip) {
        tip.invalidate(reason: .actionPerformed)
    }
}

/// Whether a launch gets the first-run tips at all, and from which store.
nonisolated enum TipLaunch: Equatable {
    /// UI automation that asked for tips with `--ui-test-tips`: an empty store
    /// of its own, so the launch sees what a first one does.
    case fresh
    /// Every launch a hiker makes: TipKit's own store, in the app's container.
    case live
    /// No TipKit at all: for a launch hosting a test bundle, for UI automation
    /// that did not ask, and for a launch whose store failed to open, whose
    /// empty library says nothing about whether the hiker is new.
    case off

    init(isHostingTests: Bool, isUITesting: Bool, showsTips: Bool, storeFailed: Bool) {
        if isHostingTests || storeFailed {
            self = .off
        } else if isUITesting {
            self = showsTips ? .fresh : .off
        } else {
            self = .live
        }
    }
}

// `nonisolated` for the reason the sheet-depth key's extension is: `@Entry`
// writes its key as a type nested in this extension. See *Concurrency* in
// `AGENTS.md`.
nonisolated extension EnvironmentValues {
    /// The first-run tips, or `nil` for a launch that shows none. Set once, by
    /// the app's root view.
    @Entry var appTips: AppTips?
}
