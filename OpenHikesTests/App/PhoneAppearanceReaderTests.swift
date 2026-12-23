//
//  PhoneAppearanceReaderTests.swift
//  OpenHikesTests
//
//  That the phone's appearance reaches the map, and only while somebody can
//  see it.
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Testing

/// The reader under an appearance and a phase the suite sets, in place of the
/// window's.
private struct Phone: View {
    @Observable
    final class State {
        var colorScheme: ColorScheme = .light
        var phase: ScenePhase = .active
    }

    let state: State
    let settings: StoredSettings

    var body: some View {
        PhoneAppearanceReader(settings: settings)
            .environment(\.colorScheme, state.colorScheme)
            .environment(\.scenePhase, state.phase)
    }
}

@MainActor
@Suite("Phone appearance reader")
struct PhoneAppearanceReaderTests {
    private func settings() throws -> StoredSettings {
        StoredSettings(
            defaults: try #require(UserDefaults(suiteName: "PhoneAppearanceReaderTests-\(UUID().uuidString)"))
        )
    }

    @Test("a first launch on a dark phone draws OpenHikes Dark")
    func firstLaunchInTheDark() async throws {
        let settings = try settings()
        let phone = Phone.State()
        phone.colorScheme = .dark
        let window = try HostedWindow(Phone(state: phone, settings: settings))
        defer { window.dismiss() }

        await window.settle(until: "the reader has reported the dark phone") {
            settings.tileProviderID == TileProvider.openHikesDark.id
        }
    }

    @Test("a phone that turned dark while the app was away changes the map as it comes back, and not before")
    func turnsDarkInTheBackground() async throws {
        let settings = try settings()
        settings.chooseMap(.openHikesTerrain)
        let phone = Phone.State()
        let window = try HostedWindow(Phone(state: phone, settings: settings))
        defer { window.dismiss() }
        window.render()

        phone.phase = .background
        phone.colorScheme = .dark
        window.render()
        #expect(settings.tileProviderID == TileProvider.openHikesTerrain.id)

        phone.phase = .inactive
        await window.settle(until: "the app has come back to a dark phone") {
            settings.tileProviderID == TileProvider.openHikesTerrainDark.id
        }
    }

    @Test("the appearance is followed in every phase but the background")
    func phases() {
        for scheme in [ColorScheme.light, .dark] {
            #expect(PhoneAppearanceReader.followed(scheme, in: .background) == nil)
            #expect(PhoneAppearanceReader.followed(scheme, in: .inactive) == scheme)
            #expect(PhoneAppearanceReader.followed(scheme, in: .active) == scheme)
        }
    }
}
