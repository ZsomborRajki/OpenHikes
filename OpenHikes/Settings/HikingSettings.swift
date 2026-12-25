//
//  HikingSettings.swift
//  OpenHikes
//
//  The settings page for what the app does while a hike is under way. *Hiking*
//  rather than *Recording*, because two of the three switches also apply to a
//  trail that is followed without recording. ``SettingsView`` leaves it out on
//  a Mac.
//

import SwiftUI

struct HikingSettings: View {
    @AppStorage(.autoPause) private var autoPauseEnabled: Bool
    @AppStorage(.movementReminders) private var movementRemindersEnabled: Bool
    @AppStorage(.keepScreenAwake) private var keepScreenAwake: Bool

    /// A key of its own, because "Hiking" is also a difficulty grade in
    /// English, which Russian and Ukrainian say differently.
    static var title: String { String(localized: "settings.hiking", defaultValue: "Hiking") }

    var body: some View {
        Form {
            autoPauseSection
            movementReminderSection
            displaySection
        }
        .navigationTitle(Self.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// Named as Apple names its own, in Settings › Workout. The five minutes
    /// is ``AutoPausePolicy/minimumStopSeconds``.
    private var autoPauseSection: some View {
        Section {
            Toggle("Auto-Pause", isOn: $autoPauseEnabled)
                .accessibilityIdentifier("auto-pause-toggle")
        } footer: {
            Text("Pauses a recording when you stop somewhere for five minutes, and resumes it when you walk on.")
        }
    }

    /// One switch for every reminder ``MovementReminderController`` decides,
    /// and the footer lists each. The fifteen minutes is
    /// ``MovementReminderPolicy/stillFor`` and the thirty
    /// ``MovementReminderPolicy/autoPausedFor``. Severe weather is not behind
    /// this switch, and the footer does not claim it.
    private var movementReminderSection: some View {
        Section {
            Toggle("Hike Reminders", isOn: $movementRemindersEnabled)
                .accessibilityIdentifier("movement-reminders-toggle")
        } footer: {
            Text("""
            Notifies you when you set off while a hike is paused, stop for 15 minutes while \
            recording or 30 minutes on Auto-Pause, leave the trail you’re following, or may finish \
            after dark.
            """)
        }
    }

    /// The footer says that this costs battery, and that OpenHikes has to be
    /// open, because a hiker who read it as "for the whole hike" would decline
    /// something they want.
    private var displaySection: some View {
        Section {
            Toggle("Keep the Screen On", isOn: $keepScreenAwake)
                .accessibilityIdentifier("keep-screen-awake-toggle")
        } footer: {
            Text("""
            Keeps the screen on while you record or hike a trail with OpenHikes open. \
            This uses more battery.
            """)
        }
    }
}
