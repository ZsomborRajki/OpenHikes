//
//  MapAttributionViewTests.swift
//  OpenHikesTests
//
//  The credit line drawn on the map. Every provider here requires the credit
//  to be present *and* linked, so what is asserted is exactly that: the words
//  the provider's terms ask for, and a tap that reaches the licence.
//
//  A UIKit view rather than a SwiftUI one, so this drives it directly instead
//  of through the map — see ``MapAttributionView`` for why it is a subview.
//

import Foundation
@testable import OpenHikes
import RealModule
import Testing
#if canImport(UIKit)
import UIKit

@Suite("Map attribution")
struct MapAttributionViewTests {
    /// Collects what a tap would have opened, so no test reaches Safari.
    private final class OpenedLinks {
        private(set) var urls: [URL] = []

        func record(_ url: URL) { urls.append(url) }
    }

    private func makeView() -> (view: MapAttributionView, opened: OpenedLinks) {
        let opened = OpenedLinks()
        let view = MapAttributionView { url in opened.record(url) }
        return (view, opened)
    }

    private func button(in view: MapAttributionView) -> UIButton? {
        view.subviews.compactMap { $0 as? UIButton }.first
    }

    private func label(in view: MapAttributionView) -> UILabel? {
        view.subviews
            .flatMap(\.subviews)
            .flatMap(\.subviews)
            .compactMap { $0 as? UILabel }
            .first
    }

    @Test("a raster provider's credits are shown compactly and spoken in full")
    func showsEveryCredit() {
        let (view, _) = makeView()
        let attribution = TileProvider.openStreetMap.attribution
        view.update(with: attribution)

        #expect(!view.isHidden)
        #expect(label(in: view)?.text == attribution.compactText)
        #expect(button(in: view)?.accessibilityLabel == attribution.plainText)
        // Both parties named: the map's data, and its landcover's.
        #expect(attribution.plainText.contains("OpenStreetMap"))
        #expect(attribution.plainText.contains("ESA WorldCover"))
    }

    /// The map is the space-constrained placement, so it drops the decoration
    /// — and nothing else. Every party a provider's terms require stays named,
    /// which is the half of this that is a licensing obligation rather than a
    /// layout preference.
    @Test(
        "the compact line names every required party",
        arguments: [
            (TileProvider.openStreetMap, "© OpenStreetMap, ESA WorldCover"),
            (TileProvider.openHikesTerrain, "© OpenStreetMap, ESA WorldCover, Copernicus"),
            (TileProvider.openStreetMapRaster, "© OpenStreetMap"),
        ]
    )
    func compactLineKeepsEveryParty(provider: TileProvider, expected: String) {
        let (view, _) = makeView()
        view.update(with: provider.attribution)

        #expect(label(in: view)?.text == expected)
        #expect(expected.count <= provider.attribution.plainText.count)
        // A shortened credit still has to reach every licence it names.
        #expect(
            provider.attribution.credits.allSatisfy { credit in
                expected.contains(credit.compactTitle) && credit.url != nil
            }
        )
    }

    /// What it reaches past its glass is an unseen strip that takes the taps of
    /// what is under it. Pulled wide, weakly, because a width its constraints
    /// leave open comes out as wide as it may be in the app and narrow here.
    @Test("the line is no wider than the glass it draws")
    func lineIsAsWideAsItsGlass() {
        let (view, _) = makeView()
        view.update(with: TileProvider.openStreetMap.attribution)
        view.translatesAutoresizingMaskIntoConstraints = false
        let map = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 100))
        map.addSubview(view)
        let pull = view.trailingAnchor.constraint(equalTo: map.trailingAnchor)
        pull.priority = .fittingSizeLevel
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: map.leadingAnchor),
            view.bottomAnchor.constraint(equalTo: map.bottomAnchor),
            pull,
        ])
        map.layoutIfNeeded()

        #expect(view.subviews.first?.frame.width == view.bounds.width)
        #expect(view.bounds.width < map.bounds.width)
    }

    @Test("a line that grows with the text size opens its licenses over its whole height")
    func buttonGrowsWithTheLine() throws {
        let (view, _) = makeView()
        view.update(with: TileProvider.openHikesTerrain.attribution)
        view.translatesAutoresizingMaskIntoConstraints = false
        let controller = UIViewController()
        let map = try #require(controller.view)
        map.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: map.leadingAnchor),
            view.trailingAnchor.constraint(lessThanOrEqualTo: map.trailingAnchor),
            view.centerYAnchor.constraint(equalTo: map.centerYAnchor),
        ])
        map.traitOverrides.preferredContentSizeCategory = .large
        let window = try HostedWindow(controller: controller)
        defer { window.dismiss() }
        let button = try #require(button(in: view))
        #expect(button.frame.height == AccessibilityMetrics.minimumTapTarget)
        #expect(view.bounds.height < button.frame.height, "a line of one row is not stretched to the target")

        map.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        window.render()
        try #require(view.bounds.height > AccessibilityMetrics.minimumTapTarget)
        #expect(button.frame.height.isApproximatelyEqual(to: view.bounds.height, absoluteTolerance: 1))
    }

    /// MapKit draws its own **Legal** link over the system base map, and
    /// reproducing it would credit Apple twice and link neither.
    @Test("the system base map draws no credit of ours")
    func hidesWhenMapKitCredits() {
        let (view, _) = makeView()
        view.update(with: TileProvider.appleMaps.attribution)
        #expect(view.isHidden)
    }

    @Test("no source at all draws nothing")
    func hidesWithoutASource() {
        let (view, _) = makeView()
        // Before anything has been applied at all: a view that started visible
        // would draw an empty pill over the map on the frames before a source
        // resolves, and `update(with:)` would return early rather than fix it.
        #expect(view.isHidden)

        view.update(with: TileProvider.openStreetMap.attribution)
        #expect(!view.isHidden)

        view.update(with: nil)
        #expect(view.isHidden)
    }

    /// One credit is one destination, so the tap goes straight there rather
    /// than through a menu of one.
    @Test("a single credit opens its licence directly")
    func singleCreditOpensDirectly() {
        let (view, opened) = makeView()
        view.update(with: .hikingRoutes)

        let target = button(in: view)
        #expect(target?.menu == nil)
        #expect(target?.showsMenuAsPrimaryAction == false)

        target?.sendActions(for: .primaryActionTriggered)
        #expect(opened.urls == [TileAttribution.Credit.openStreetMap.url].compactMap(\.self))
    }

    /// Three parties cannot share one destination, so they become a menu —
    /// with every one of them reachable, which is what "working links" means.
    @Test("every credit of a multi-party source is reachable")
    func multipleCreditsBecomeAMenu() {
        let (view, _) = makeView()
        let attribution = TileProvider.openHikesTerrain.attribution
        view.update(with: attribution)

        let target = button(in: view)
        #expect(target?.showsMenuAsPrimaryAction == true)
        let titles = target?.menu?.children.map(\.title) ?? []
        #expect(titles == attribution.credits.map(\.title))
    }

    /// Rebuilt on a change and left alone otherwise: `update(with:)` is reached
    /// from every tile-source pass, and none of those may rewrite the line.
    @Test("re-applying the same credits changes nothing")
    func repeatedUpdatesAreIdempotent() {
        let (view, _) = makeView()
        let attribution = TileProvider.openHikesTerrain.attribution
        view.update(with: attribution)
        let first = view.subviews.first
        view.update(with: attribution)
        #expect(view.subviews.first === first)
        #expect(label(in: view)?.text == attribution.compactText)
    }
}
#endif
