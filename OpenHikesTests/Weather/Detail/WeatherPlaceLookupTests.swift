//
//  WeatherPlaceLookupTests.swift
//  OpenHikesTests
//
//  That the open detail sheet asks where its forecast is from again when a
//  reading fetched somewhere else lands under it (#1991).
//
//  A trail's reading follows the hiker, and across the Arizona–Utah line the
//  next one is another town's, with days that begin at another zone's
//  midnight. The sheet used to ask once, as it opened, so its hours and days
//  were named in the reader's zone until it was closed and opened again.
//  `WeatherPlaceNameTests` holds the manager to forgetting the old answer and
//  finding the new one when asked; these hold the sheet to asking, through
//  the modifier it applies, hosted without the sheet, whose credits ask
//  WeatherKit. And to asking no more than that: the key the lookup restarts
//  on is held to the hiker's steps, a reading where the last one was and
//  the hiker's own forecast, and its read to the modifier's body.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import SwiftUI
import Testing

/// Answers each town it knows with its name and zone, and records what it
/// was asked.
@MainActor
private final class BorderPlaceNames: WeatherPlaceNaming {
    private let towns: [(coordinate: CLLocationCoordinate2D, place: WeatherPlaceDescription)]
    private(set) var asked: [CLLocationCoordinate2D] = []

    init(_ towns: [(coordinate: CLLocationCoordinate2D, place: WeatherPlaceDescription)]) {
        self.towns = towns
    }

    func place(at coordinate: CLLocationCoordinate2D) -> WeatherPlaceDescription? {
        asked.append(coordinate)
        return towns.first { town in
            town.coordinate.latitude == coordinate.latitude && town.coordinate.longitude == coordinate.longitude
        }?.place
    }
}

/// Answers only when the test lets it, as a geocoder still out on the network
/// does, and answers nothing to a lookup cancelled meanwhile, as
/// ``WeatherPlaceNaming`` says a cancelled request does.
@MainActor
private final class HeldPlaceNames: WeatherPlaceNaming {
    private let answer: WeatherPlaceDescription
    private var held: [CheckedContinuation<Void, Never>] = []
    private(set) var asked: [CLLocationCoordinate2D] = []

    init(_ answer: WeatherPlaceDescription) {
        self.answer = answer
    }

    func place(at coordinate: CLLocationCoordinate2D) async -> WeatherPlaceDescription? {
        asked.append(coordinate)
        await withCheckedContinuation { held.append($0) }
        return Task.isCancelled ? nil : answer
    }

    func answerAll() {
        let waiting = held
        held = []
        waiting.forEach { $0.resume() }
    }
}

/// The lookup the sheet applies, and nothing else of the sheet.
private struct LookupProbe: View {
    let weather: WeatherManager
    let counter: BodyCounter

    var body: some View {
        counter.record()
        return Text(verbatim: "Weather")
            .weatherPlaceLookup(weather)
    }
}

@MainActor
@Suite("Weather place lookup")
struct WeatherPlaceLookupTests {
    /// Twin towns on the Arizona–Utah line, a mile apart and, in summer, an
    /// hour apart.
    private static let coloradoCity = CLLocationCoordinate2D(latitude: 36.9908, longitude: -112.9757)
    private static let hildale = CLLocationCoordinate2D(latitude: 37.0036, longitude: -112.9663)
    /// Between the two, where the hiker walks before a reading lands.
    private static let midway = CLLocationCoordinate2D(latitude: 36.9972, longitude: -112.9710)

    private let names = BorderPlaceNames([
        (Self.coloradoCity, Self.town("Colorado City", zone: "America/Phoenix")),
        (Self.hildale, Self.town("Hildale", zone: "America/Denver")),
    ])
    private let arizona = WeatherSubject.trail(Self.coloradoCity, hikeID: UUID(), name: "Canyon loop")

    private static func town(_ name: String, zone: String) -> WeatherPlaceDescription {
        WeatherPlaceDescription(cityName: name, timeZone: TimeZone(identifier: zone))
    }

    private func manager() -> WeatherManager {
        WeatherManager(placeNames: names, widgetPublisher: .inert)
    }

    /// A reading as a fetch leaves it in the cache. Only where it was fetched
    /// matters here, so the weather in it is anything.
    private func reading(capturedAt: Date) -> WeatherSnapshot {
        WeatherSnapshot(
            symbolName: "sun.max.fill",
            temperature: Measurement(value: 31, unit: UnitTemperature.celsius),
            conditionDescription: "Clear",
            capturedAt: capturedAt,
            conditions: .preview
        )
    }

    private func host(_ weather: WeatherManager, counter: BodyCounter = BodyCounter()) throws -> UIWindow {
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: LookupProbe(weather: weather, counter: counter))
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func dismiss(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Waits for `condition`, laying the window out at every check: a window
    /// a suite hosts beside the app's can skip a view's actions on a pass
    /// nothing lays it out for (`MapSearchFieldIsolationTests`).
    private func settle(
        _ window: UIWindow,
        until description: Comment,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ condition: @escaping @MainActor () -> Bool
    ) async {
        await settleDelegateHop(until: description, sourceLocation: sourceLocation) {
            window.rootViewController?.view.setNeedsLayout()
            window.layoutIfNeeded()
            return condition()
        }
    }
}

// MARK: - The sheet asks

extension WeatherPlaceLookupTests {
    /// The bug: the badge follows the hiker over the line at once, its
    /// reading only when the next fetch lands, and that reading is Utah's.
    /// Arizona's answer no longer stands for it, and the open sheet has to
    /// ask about Hildale by itself.
    @Test("a reading fetched across a zone border is asked about while the sheet stays open")
    func aReadingAcrossTheBorderIsAskedAbout() async throws {
        let manager = manager()
        let fetched = Date.now
        manager.applyUITestSnapshot(reading(capturedAt: fetched), subject: arizona)
        let window = try host(manager)
        defer { dismiss(window) }
        await settle(window, until: "the sheet asked where Arizona's reading is from") {
            manager.forecastTimeZone?.identifier == "America/Phoenix"
        }

        let utah = arizona.moved(to: Self.hildale)
        manager.focus(on: utah, willRequest: true)
        manager.applyUITestSnapshot(reading(capturedAt: fetched.addingTimeInterval(60)), subject: utah)
        await settle(window, until: "the sheet asked where Utah's reading is from") {
            manager.forecastTimeZone?.identifier == "America/Denver"
        }

        #expect(manager.cityName == "Hildale")
        #expect(names.asked.count == 2)
        #expect(names.asked.last?.latitude == Self.hildale.latitude)
    }

    /// Opened while the first reading is on its way, the sheet asks about
    /// the trail where it found it, for the title. The hiker walks over the
    /// line before the reading lands, and the reading is Utah's: one more
    /// question, about where it was fetched. That the steps between ask
    /// nothing is held on the key below, because a hosted sheet need not
    /// draw each step before the next.
    @Test("a sheet opened before the reading asks again where the reading lands")
    func aSheetOpenedBeforeTheReadingAsksWhereItLands() async throws {
        let manager = manager()
        manager.focus(on: arizona, willRequest: true)
        let window = try host(manager)
        defer { dismiss(window) }
        await settle(window, until: "the sheet asked about the trail for its title") {
            manager.cityName == "Colorado City"
        }

        let utah = arizona.moved(to: Self.hildale)
        manager.focus(on: arizona.moved(to: Self.midway), willRequest: true)
        manager.focus(on: utah, willRequest: true)
        manager.applyUITestSnapshot(reading(capturedAt: .now), subject: utah)
        await settle(window, until: "the sheet asked where Utah's reading is from") {
            manager.forecastTimeZone?.identifier == "America/Denver"
        }

        #expect(names.asked.map(\.latitude) == [Self.coloradoCity.latitude, Self.hildale.latitude])
    }

    /// The key reads the badge's state, which moves with every reading and
    /// with every step a trail takes after the hiker. Read by the modifier's
    /// own body, a change re-runs the modifier and leaves the view that
    /// applies it alone. Watched failing with the key read in the probe's
    /// body as well.
    @Test("a reading landing re-runs the lookup, not the view that applies it")
    func aReadingLandingStaysInTheModifier() async throws {
        let manager = manager()
        let fetched = Date.now
        manager.applyUITestSnapshot(reading(capturedAt: fetched), subject: arizona)
        let counter = BodyCounter()
        let window = try host(manager, counter: counter)
        defer { dismiss(window) }
        await settle(window, until: "the sheet asked where Arizona's reading is from") {
            manager.forecastTimeZone?.identifier == "America/Phoenix"
        }
        let before = counter.count

        let utah = arizona.moved(to: Self.hildale)
        manager.focus(on: utah, willRequest: true)
        manager.applyUITestSnapshot(reading(capturedAt: fetched.addingTimeInterval(60)), subject: utah)
        await settle(window, until: "the sheet asked where Utah's reading is from") {
            manager.forecastTimeZone?.identifier == "America/Denver"
        }

        #expect(before > 0, "precondition: the probe rendered at all")
        #expect(counter.count == before, "the view applying the lookup reads no reading")
    }
}

// MARK: - What it is keyed on

extension WeatherPlaceLookupTests {
    /// The steps between are the hiker's, not a reading's: until a reading
    /// lands there is no fetch location for a zone to belong to.
    @Test("walking on before a reading lands asks nothing")
    func walkingBeforeAReadingAsksNothing() throws {
        let manager = manager()
        manager.focus(on: arizona, willRequest: true)
        let asked = try #require(manager.placeQuestion)

        let utah = arizona.moved(to: Self.hildale)
        manager.focus(on: arizona.moved(to: Self.midway), willRequest: true)
        manager.focus(on: utah, willRequest: true)
        #expect(manager.placeQuestion == asked)

        manager.applyUITestSnapshot(reading(capturedAt: .now), subject: utah)
        #expect(manager.placeQuestion != asked, "a reading landed, fetched in Utah")
    }

    /// The badge follows the hiker at once, and the reading on it is still
    /// the one fetched in Arizona, which is what the zone is about.
    @Test("walking on under a reading asks nothing until the next one lands")
    func walkingUnderAReadingAsksNothing() throws {
        let manager = manager()
        let fetched = Date.now
        manager.applyUITestSnapshot(reading(capturedAt: fetched), subject: arizona)
        let asked = try #require(manager.placeQuestion)

        let utah = arizona.moved(to: Self.hildale)
        manager.focus(on: arizona.moved(to: Self.midway), willRequest: true)
        manager.focus(on: utah, willRequest: true)
        #expect(manager.placeQuestion == asked)

        manager.applyUITestSnapshot(reading(capturedAt: fetched.addingTimeInterval(60)), subject: utah)
        #expect(manager.placeQuestion != asked)
    }

    /// A fresh reading fetched where the last one was is the same place: the
    /// geocoder has nothing new to say about it.
    @Test("a newer reading from the same place asks nothing")
    func aNewerReadingInPlaceAsksNothing() throws {
        let manager = manager()
        let fetched = Date.now
        manager.applyUITestSnapshot(reading(capturedAt: fetched), subject: arizona)
        let asked = try #require(manager.placeQuestion)

        manager.applyUITestSnapshot(reading(capturedAt: fetched.addingTimeInterval(600)), subject: arizona)

        #expect(manager.placeQuestion == asked)
    }

    /// Another trail is another title, before its reading lands as after.
    @Test("another subject is asked about before its reading lands")
    func anotherSubjectIsAskedAbout() throws {
        let manager = manager()
        manager.focus(on: arizona, willRequest: true)
        let asked = try #require(manager.placeQuestion)

        manager.focus(on: .trail(Self.hildale, hikeID: UUID(), name: "Canyon rim"), willRequest: true)

        #expect(manager.placeQuestion != asked)
    }

    /// `me` is *here*, which the sheet names in the reader's zone, so
    /// nothing about it is worth a restart, wherever its readings land.
    @Test("the hiker's own forecast asks nothing")
    func hereAsksNothing() {
        let manager = manager()
        #expect(manager.placeQuestion == nil, "no subject yet")

        manager.applyUITestSnapshot(reading(capturedAt: .now), subject: .me(Self.coloradoCity))

        #expect(manager.placeQuestion == nil)
    }
}

// MARK: - One question at a time

extension WeatherPlaceLookupTests {
    /// The sheet opens on a trail whose first reading is on its way, and asks
    /// the geocoder about the trail for its title. WeatherKit answers first,
    /// for the same spot, which moves the key while the geocode is still out:
    /// the lookup is cancelled and started again, as `.task(id:)` does. The
    /// second lookup waits for the first one's answer, rather than cancelling
    /// it and sending the same question again with the title waiting on it.
    ///
    /// Driven by hand rather than through a hosted sheet, because nothing a
    /// hosted sheet shows says when the restarted lookup has reached the
    /// geocode, and an answer let through before that would pass without the
    /// fix. `Task.immediate`, iOS 26's, runs each lookup that far before
    /// handing back; the lookup it drives is the same code on every release.
    /// Watched failing with the geocode asked of the caller again, and with
    /// the join kept but the geocode run in the caller's own task, cancelled
    /// with it.
    @available(iOS 26.0, *)
    @Test("a reading landing for the place being asked about joins the lookup")
    func aReadingLandingMidLookupJoinsIt() async {
        let names = HeldPlaceNames(Self.town("Colorado City", zone: "America/Phoenix"))
        let manager = WeatherManager(placeNames: names, widgetPublisher: .inert)
        manager.focus(on: arizona, willRequest: true)
        let opened = manager.placeQuestion
        let opening = Task.immediate { @MainActor in await manager.resolvePlace() }
        await settleDelegateHop(until: "the geocoder was asked about the trail") { names.asked.count == 1 }

        manager.applyUITestSnapshot(reading(capturedAt: .now), subject: arizona)
        #expect(manager.placeQuestion != opened, "precondition: the key moved, so the sheet restarts its lookup")
        opening.cancel()
        let restarted = Task.immediate { @MainActor in await manager.resolvePlace() }
        names.answerAll()
        await opening.value
        await restarted.value

        #expect(names.asked.count == 1, "one geocode for one place")
        #expect(manager.cityName == "Colorado City")
        #expect(manager.forecastTimeZone?.identifier == "America/Phoenix")
    }
}
