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

    private let manager = WeatherManager(widgetPublisher: .inert)

    private func host() throws -> HostedWindow {
        try HostedWindow(
            WeatherDetailPage(
                weather: manager,
                placeName: Self.vienna.placeName,
                eyebrow: nil,
                clock: WeatherForecastClock(),
                marks: nil
            )
        )
    }

    private static func isSpinning(_ window: HostedWindow) -> Bool {
        holdsSpinner(window.window)
    }

    private static func holdsSpinner(_ view: UIView) -> Bool {
        view is UIActivityIndicatorView || view.subviews.contains(where: holdsSpinner)
    }

    @Test("the sheet spins until its reading lands")
    func spinsUntilTheReadingLands() async throws {
        manager.focus(on: Self.vienna, willRequest: true)
        let window = try host()
        defer { window.dismiss() }
        await window.settle(until: "the forecast is loading") { Self.isSpinning(window) }

        manager.applyUITestSnapshot(.clear(celsius: 12), subject: Self.vienna)
        await window.settle(until: "the reading is in the spinner's place") { !Self.isSpinning(window) }
    }

    @Test("the sheet spins until the forecast turns out not to be had")
    func spinsUntilTheForecastFails() async throws {
        manager.focus(on: Self.vienna, willRequest: true)
        let window = try host()
        defer { window.dismiss() }
        await window.settle(until: "the forecast is loading") { Self.isSpinning(window) }

        manager.focus(on: Self.vienna, willRequest: false)
        await window.settle(until: "the notice is in the spinner's place") { !Self.isSpinning(window) }
    }

    /// What a recording that begins before any fix does to the reading.
    @Test("a sheet left with no subject waits for the next one")
    func spinsWithNoSubject() async throws {
        manager.applyUITestSnapshot(.clear(celsius: 12), subject: Self.vienna)
        let window = try host()
        defer { window.dismiss() }
        #expect(!Self.isSpinning(window))

        manager.focus(on: nil, willRequest: false)
        await window.settle(until: "the next forecast is awaited") { Self.isSpinning(window) }
    }

    @Test("VoiceOver hears what the badge says of a forecast on its way")
    func speaksLoading() {
        let hero = WeatherHero(snapshot: nil, placeName: Self.vienna.placeName, eyebrow: nil, today: nil)
        #expect(hero.spoken == "Loading")
    }
}
