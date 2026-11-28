//
//  HikingSettings.swift
//  OpenHikes
//
//  The settings page for what the app does while a hike is under way: a
//  recording pausing itself, the reminders a hike can raise, and the screen
//  staying on.
//
//  *Hiking* rather than *Recording*, because two of the three also apply to
//  a trail that is followed without recording. Left out on a Mac — see
//  ``SettingsView``, which decides that.
//
//  Each switch is a section of its own with its footer under it, the way
//  Apple sets a switch that needs a sentence, and each `@AppStorage` is this
//  page's input and not the menu's.
//

import SwiftUI

struct HikingSettings: View {
    @AppStorage(SettingsKey.autoPauseEnabled) private var autoPauseEnabled = SettingsDefault.autoPauseEnabled
    @AppStorage(SettingsKey.movementRemindersEnabled) private var movementRemindersEnabled =
        SettingsDefault.movementRemindersEnabled
    @AppStorage(SettingsKey.keepScreenAwake) private var keepScreenAwake = SettingsDefault.keepScreenAwake

    /// A key of its own for the "Hiking" that the easiest difficulty grade
    /// also reads in English: there it is a grade, and here it is being out
    /// on a hike, which Russian and Ukrainian say differently.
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

    /// On by default — see ``SettingsDefault/autoPauseEnabled``. Named as
    /// Apple names its own, in Settings › Workout. The five minutes is
    /// ``AutoPausePolicy/minimumStopSeconds``.
    private var autoPauseSection: some View {
        Section {
            Toggle("Auto-Pause", isOn: $autoPauseEnabled)
                .accessibilityIdentifier("auto-pause-toggle")
        } footer: {
            Text("Pauses a recording when you stop somewhere for five minutes, and resumes it when you walk on.")
        }
    }

    /// On by default — see ``SettingsDefault/movementRemindersEnabled``.
    ///
    /// One switch for every reminder ``MovementReminderController`` decides:
    /// resume and pause for a recording, a long auto-pause, resume for a
    /// walk, and the two a followed trail adds — off the trail, and finishing
    /// after dark. It was named for the first two alone and the others
    /// arrived behind it, so it is named for all of them now, and the footer
    /// lists each in a clause. The fifteen minutes is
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

    /// The one switch that can cost a hiker battery rather than save it, and
    /// so the one whose footer has to say what it costs.
    ///
    /// Off by default — see ``SettingsDefault/keepScreenAwake``. The footer
    /// names the scope because the scope is what makes the switch affordable:
    /// it holds the display only while a hike is live and the app is in
    /// front. A hiker who reads "keep the screen on" as "for the whole hike"
    /// would decline something they would in fact want.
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
