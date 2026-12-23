//
//  PhoneAppearanceReader.swift
//  OpenHikes
//
//  Where the phone's appearance is read for the map (``MapChoice``). A view of
//  its own for the reason ``SheetLayoutReader`` is one.
//

import SwiftUI

struct PhoneAppearanceReader: View {
    let settings: StoredSettings

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    /// The appearance the map is to suit, or `nil` while there is none.
    ///
    /// On its way to the background the system draws the app in both
    /// appearances for the app switcher. Followed, each would change the map
    /// and load its tiles with nobody looking.
    static func followed(_ colorScheme: ColorScheme, in phase: ScenePhase) -> ColorScheme? {
        phase == .background ? nil : colorScheme
    }

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: Self.followed(colorScheme, in: scenePhase), initial: true) { _, followed in
                if let followed { settings.phoneAppearanceDidChange(isDark: followed == .dark) }
            }
    }
}
