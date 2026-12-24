//
//  ScreenClaimsTests+Holding.swift
//  OpenHikesTests
//
//  How a screen holds its claims: through the modifiers the app's screens use,
//  in a navigation stack of its own, because the claims are made and handed
//  back by SwiftUI's appearing and disappearing.
//

import CoreLocation
import Foundation
import Observation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

private enum StackedScreen: Hashable {
    case claiming
    case covering
}

/// The stack, what its first screen is about, and the map's three controllers.
@MainActor
@Observable
private final class ClaimingStack {
    var path: [StackedScreen] = []
    /// ``savedHike``, or `nil` as before a recording starts.
    var hike: Hike?
    var placeID: UUID?
    var photos = [ClaimingStack.photo(1)]
    var rows = [ClaimingStack.row(1)]

    @ObservationIgnored let savedHike: Hike
    /// Kept alive for ``savedHike``.
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored let capture = PhotoCaptureController()
    @ObservationIgnored let photoPins: PhotoMapPinController
    @ObservationIgnored let placePins = TrailPlacePinController()
    /// How many photographs the covering screen has heard of.
    @ObservationIgnored var heardWhileCovering = 0
    /// How many screens were up at each claim the first of them made.
    @ObservationIgnored var claimedUnder: [Int] = []

    init() throws {
        context = try Fixture.modelContext()
        savedHike = Fixture.hike(in: context)
        photoPins = PhotoMapPinController(store: PhotoStoreSandbox().store)
    }

    var holdsNothing: Bool {
        photoPins.pins.isEmpty && placePins.rows.isEmpty && !capture.isAvailable
    }

    private static let latitude = 47.0
    private static let longitude = 12.0

    static func photo(_ step: Double) -> HikePhoto {
        HikePhoto(
            capturedAt: Date(timeIntervalSince1970: step),
            coordinate: CLLocationCoordinate2D(latitude: latitude + step, longitude: longitude)
        )
    }

    static func row(_ step: Double) -> TrailPlaceRow {
        TrailPlaceRow(place: TrailPlace(latitude: latitude + step, longitude: longitude))
    }
}

private struct ClaimingStackView: View {
    @Bindable var stack: ClaimingStack

    var body: some View {
        NavigationStack(path: $stack.path) {
            Text(verbatim: "library")
                .navigationDestination(for: StackedScreen.self) { screen in
                    switch screen {
                    case .claiming: ClaimingScreen(stack: stack)
                    case .covering: CoveringScreen(stack: stack)
                    }
                }
        }
    }
}

private struct ClaimingScreen: View {
    let stack: ClaimingStack

    var body: some View {
        Text(verbatim: "claiming")
            .photoCaptureSubject(stack.capture, for: stack.hike, place: stack.placeID) { _ in nil }
            .photoMapPins(stack.photoPins, photos: .hike(stack.photos)) { _ in /* no-op */ }
            .trailPlacePins(stack.placePins, rows: stack.rows)
            .screenClaim(on: stack.photos.count) { _ in
                stack.claimedUnder.append(stack.path.count)
                return stack.claimedUnder.count
            } detach: { _ in /* the controllers hold that claims go */ }
    }
}

/// Claims nothing, as *Edit Route* does.
private struct CoveringScreen: View {
    let stack: ClaimingStack

    var body: some View {
        Text(verbatim: "covering")
            .onChange(of: stack.photos.count, initial: true) { _, count in stack.heardWhileCovering = count }
    }
}

extension ScreenClaimsTests {
    @Test("a screen's claims hear of a change while it is up, are gone while another covers it, and come back current")
    func claimsFollowTheirScreen() async throws {
        let stack = try ClaimingStack()
        stack.hike = stack.savedHike
        let window = try HostedWindow(ClaimingStackView(stack: stack))
        defer { window.dismiss() }

        stack.path = [.claiming]
        await window.settle(until: "the screen claimed the pins and the pill") {
            stack.photoPins.pins.count == 1 && stack.placePins.rows.count == 1 && stack.capture.isAvailable
        }

        stack.photos.append(ClaimingStack.photo(2))
        stack.rows.append(ClaimingStack.row(2))
        await window.settle(until: "its pins took the change") {
            stack.photoPins.pins.count == 2 && stack.placePins.rows.count == 2
        }

        stack.path.append(.covering)
        await window.settle(until: "the covered screen handed its claims back") { stack.holdsNothing }

        let placeID = UUID()
        stack.photos.append(ClaimingStack.photo(3))
        stack.rows.append(ClaimingStack.row(3))
        stack.placeID = placeID
        await window.settle(until: "the change was heard") { stack.heardWhileCovering == 3 }
        // Ordering only: a claim that must not be made leaves nothing to wait
        // for, so this lets the covered screen hear the change too.
        await settleDelegateHop()
        window.render()
        #expect(stack.holdsNothing, "a covered screen claims nothing, whatever changes under it")

        stack.path.removeLast()
        await window.settle(until: "the screen claimed again, with what changed meanwhile") {
            stack.photoPins.pins.count == 3 && stack.placePins.rows.count == 3
                && stack.capture.currentSubject()?.placeID == placeID
        }
        #expect(!stack.claimedUnder.contains(2), "and claimed nothing before it was back")

        stack.path = []
        await window.settle(until: "the screen left with its claims") { stack.holdsNothing }
    }

    /// The recording's screen is up before its hike exists, and a place's can
    /// be replaced by another's.
    @Test("a screen takes the camera pill once it has a hike, files under its place of the moment, and lets it go")
    func pillFollowsWhatTheScreenIsAbout() async throws {
        let stack = try ClaimingStack()
        let window = try HostedWindow(ClaimingStackView(stack: stack))
        defer { window.dismiss() }

        stack.path = [.claiming]
        await window.settle(until: "the screen is up") { stack.photoPins.pins.count == 1 }
        #expect(!stack.capture.isAvailable, "there is no hike to file a photograph under")

        stack.hike = stack.savedHike
        await window.settle(until: "the pill is offered") { stack.capture.isAvailable }
        #expect(stack.capture.currentSubject()?.hike === stack.savedHike)

        let placeID = UUID()
        stack.placeID = placeID
        await window.settle(until: "the pill files under the place") {
            stack.capture.currentSubject()?.placeID == placeID
        }

        stack.hike = nil
        await window.settle(until: "the pill is withdrawn") { !stack.capture.isAvailable }
    }
}
