//
//  OfflineCountriesScreenOutlinesTests.swift
//  OpenHikesTests
//
//  *Offline Maps* hosted in a window, for what it hands the map behind it:
//  the outlines follow the list and the device for as long as the screen is
//  up. What the outlines do with it is `OfflineCountryOutlinesTests`'.
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Offline Maps' outlines follow the list")
struct OfflineCountriesScreenOutlinesTests {
    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 0, x: 0, y: 0): Data("world".utf8)],
        maximumZoom: 0
    )

    private var slovenia: OfflineCountryManifest.Country { OfflineCountryFixture.country(bytes: basemap) }

    /// The next build of ``slovenia``, under the same code, reshaped.
    private var redrawn: OfflineCountryManifest.Country {
        var country = OfflineCountryFixture.country(bytes: basemap, build: "20261201")
        country.outline = OfflineCountryFixture.concaveCountry(bytes: basemap).outline
        return country
    }

    private func host(_ countries: OfflineCountries) throws -> UIWindow {
        let screen = OfflineCountriesScreen(
            countries: countries,
            locationManager: LocationManager(manager: DormantLocationSource()),
            mapController: MapController(),
            presentation: SheetPresentation(),
            list: OfflineCountriesListState()
        )
        let scene = try #require(
            UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first,
            "app-hosted tests run inside the app, which has a scene"
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: NavigationStack { screen })
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func close(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Waits for the outlines, laying the window out at every look: a hosted
    /// window left to itself can run a body and drop its `onChange`.
    private func settle(
        _ window: UIWindow,
        until effect: Comment,
        _ condition: @escaping @MainActor () -> Bool
    ) async {
        await settleDelegateHop(until: effect) {
            window.rootViewController?.view.setNeedsLayout()
            window.layoutIfNeeded()
            return condition()
        }
    }

    /// The screen reads the list as it comes up, and that read is held until
    /// the outlines of the list before it are seen. A read of the test's own
    /// could join it, and never fetch what the server answers by then.
    @Test("a list read under an open screen is outlined, the first one and a new build of an area alike")
    func followsTheList() async throws {
        for (before, after) in [([], [slovenia]), ([slovenia], [redrawn])] {
            try await OfflineCountryFixture.withDirectory { directory in
                let harness = await OfflineCountryHarness.make(in: directory, offering: before)
                let outlines = harness.countries.outlines
                harness.server.serve(OfflineCountryFixture.manifest(after))
                harness.server.hold()
                let window = try host(harness.countries)
                defer { close(window) }
                await settle(window, until: "the screen holds the map") { outlines.isActive }
                #expect(outlines.countries == before)

                harness.server.release()
                await settle(window, until: "the list read is outlined") { outlines.countries == after }
            }
        }
    }

    @Test("an area is filled as its download lands, and no longer once it is deleted")
    func followsTheDevice() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [slovenia])
            let outlines = harness.countries.outlines
            let window = try host(harness.countries)
            defer { close(window) }
            await settle(window, until: "the list is outlined") { outlines.countries == [slovenia] }
            #expect(outlines.installedIDs.isEmpty)

            harness.countries.download(slovenia)
            try harness.land([.basemap: basemap])
            await settle(window, until: "the area is filled") { outlines.installedIDs == ["SI"] }

            harness.countries.delete("SI")
            await settle(window, until: "the area is no longer filled") { outlines.installedIDs.isEmpty }
        }
    }
}
