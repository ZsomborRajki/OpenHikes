//
//  WeatherDetailPageTests.swift
//  OpenHikesTests
//
//  That an open weather sheet with no reading says one is on its way, until
//  the answer lands. The page is hosted without `WeatherDetailView`, whose
//  credits ask WeatherKit.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Weather detail page")
struct WeatherDetailPageTests {
    private static let vienna = WeatherSubject.place(
        CLLocationCoordinate2D(latitude: 48.2082, longitude: 16.3738),
        name: "Vienna"
    )

    private static func host(_ manager: WeatherManager) throws -> HostedWindow {
        try HostedWindow(
            WeatherDetailPage(
                weather: manager,
                placeName: vienna.placeName,
                eyebrow: nil,
                clock: WeatherForecastClock(),
                marks: nil,
                moment: WeatherSheetMoment()
            )
        )
    }

    private static func views<V: UIView>(of type: V.Type, in view: UIView) -> [V] {
        (view as? V).map { [$0] } ?? view.subviews.flatMap { views(of: type, in: $0) }
    }

    private static func isSpinning(_ window: HostedWindow) -> Bool {
        !views(of: UIActivityIndicatorView.self, in: window.window).isEmpty
    }

    /// How much the page has on it.
    private static func contentHeight(_ window: HostedWindow) -> CGFloat {
        views(of: UIScrollView.self, in: window.window).first?.contentSize.height ?? 0
    }

    /// The height of a page with the credits at its foot and nothing else.
    private static func bareHeight() async throws -> CGFloat {
        let window = try host(WeatherManager(widgetPublisher: .inert))
        defer { window.dismiss() }
        await window.settle(until: "the credits are on the page") { contentHeight(window) > 0 }
        #expect(!isSpinning(window), "nothing is asked for without a subject")
        return contentHeight(window)
    }

    @Test("the sheet spins until its reading lands")
    func spinsUntilTheReadingLands() async throws {
        let manager = WeatherManager(widgetPublisher: .inert)
        manager.focus(on: Self.vienna, willRequest: true)
        let window = try Self.host(manager)
        defer { window.dismiss() }
        await window.settle(until: "the forecast is loading") { Self.isSpinning(window) }
        let loading = Self.contentHeight(window)

        manager.applyUITestSnapshot(.clear(celsius: 12), subject: Self.vienna)
        await window.settle(until: "the reading's panels are in the spinner's place") {
            !Self.isSpinning(window) && Self.contentHeight(window) > loading
        }
    }

    @Test("the sheet spins until the forecast turns out not to be had")
    func spinsUntilTheForecastFails() async throws {
        let bare = try await Self.bareHeight()
        let manager = WeatherManager(widgetPublisher: .inert)
        manager.focus(on: Self.vienna, willRequest: true)
        let window = try Self.host(manager)
        defer { window.dismiss() }
        await window.settle(until: "the forecast is loading") { Self.isSpinning(window) }

        manager.focus(on: Self.vienna, willRequest: false)
        await window.settle(until: "the notice is in the spinner's place") {
            !Self.isSpinning(window) && Self.contentHeight(window) > bare
        }
    }

    @Test("VoiceOver hears what the badge says of a forecast on its way")
    func speaksLoading() {
        let hero = WeatherHero(snapshot: nil, placeName: Self.vienna.placeName, eyebrow: nil, today: nil)
        #expect(hero.spoken == "Loading")
    }
}
