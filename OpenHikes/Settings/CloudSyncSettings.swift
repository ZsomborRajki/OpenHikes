//
//  CloudSyncSettings.swift
//  OpenHikes
//
//  iCloud sync in Settings: the row that says what it is doing, and the page
//  with the switch.
//
//  Views of their own rather than properties on ``SettingsView`` because
//  they have live state — a status that changes while the sheet is open, as
//  an account check returns or an upload finishes — and the menu must not be
//  rebuilt by it.
//
//  The row carries the status so that a problem is seen without opening
//  anything: sync is invisible when it works, so the only time anyone looks
//  is when a hike did not appear on the other device. The page's status line
//  is deliberately wordy for the same reason. "Sync Off" on its own does not
//  tell them whether to sign into iCloud, flip a switch, or wait.
//

import SwiftUI

/// *iCloud* on the settings menu, with what sync is doing under it.
struct CloudSyncSettingsRow: View {
    let sync: CloudSyncCoordinator

    var body: some View {
        NavigationLink {
            CloudSyncSettings(sync: sync)
        } label: {
            HStack(spacing: 14) {
                CloudSyncStatusSymbol(status: sync.status)
                    .font(.title)
                VStack(alignment: .leading, spacing: 2) {
                    Text(CloudSyncSettings.title)
                        .font(.headline)
                    // Never the symbol's orange: orange words on a white row
                    // are hard to read, and the symbol already says that
                    // something is wrong.
                    Text(sync.status.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            // One row, one thing said, as every composite row in the app
            // reads: what it is, then how it stands.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CloudSyncSettings.title)
            .accessibilityValue(sync.status.title)
        }
        .accessibilityIdentifier("settings-icloud")
    }
}

/// The iCloud page: what sync is doing, and the switch.
struct CloudSyncSettings: View {
    @Bindable var sync: CloudSyncCoordinator

    static var title: String { String(localized: "iCloud") }

    var body: some View {
        Form {
            Section {
                statusRow
            }
            Section {
                Toggle("Sync with iCloud", isOn: $sync.isEnabled)
                    .accessibilityIdentifier("cloud-sync-toggle")
            } footer: {
                // "Photos" rather than "photo files" for brevity: where and when
                // each was taken does sync, and another device shows the picture
                // as unavailable — see ``PhotoUnavailability``.
                Text("""
                Syncs your hikes to your other devices through your private iCloud storage. \
                Photos and offline maps stay on the device that saved them.
                """)
            }
        }
        .navigationTitle(Self.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var statusRow: some View {
        HStack(spacing: 14) {
            CloudSyncStatusSymbol(status: sync.status)
                .font(.largeTitle)
            VStack(alignment: .leading, spacing: 2) {
                Text(sync.status.title)
                    .font(.headline)
                Text(sync.status.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        // One row, one thing said: the glyph repeats what the headline already
        // states, and reading the title and the detail as separate elements
        // would make the explanation the page exists for sound like an
        // unrelated second item.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sync.status.title)
        .accessibilityValue(sync.status.detail)
        .accessibilityIdentifier("cloud-sync-status")
    }
}

/// The cloud that stands for how sync is: a tick, a slash, arrows or a
/// warning, in the color that goes with it. Sized by the font it is given.
private struct CloudSyncStatusSymbol: View {
    let status: CloudSyncStatus

    var body: some View {
        Image(systemName: symbolName)
            .foregroundStyle(symbolStyle)
            .accessibilityHidden(true)
    }

    private var symbolName: String {
        // Ahead of the account for the reason ``CloudSyncStatus/title`` gives:
        // a launch that never mirrors leaves the account unresolved, and an
        // unasked question is not a warning to raise.
        if status.activity == .disabled { return "icloud.slash.fill" }
        guard status.account.isUsable else { return "exclamationmark.icloud.fill" }
        switch status.activity {
        case .disabled, .paused: return "icloud.slash.fill"
        case .failed: return "exclamationmark.icloud.fill"
        case .idle: return "checkmark.icloud.fill"
        case .retrying: return "arrow.trianglehead.2.clockwise.rotate.90.icloud.fill"
        case .working: return "arrow.trianglehead.2.clockwise.rotate.90.icloud.fill"
        }
    }

    private var symbolStyle: Color {
        if status.activity == .disabled { return .secondary }
        guard status.account.isUsable else { return .orange }
        switch status.activity {
        case .disabled, .paused: return .secondary
        case .failed: return .orange
        case .idle: return .accentColor
        // Not the accent color: waiting on the network is not the tick of a
        // finished pass, and not orange either — there is nothing to fix.
        case .retrying: return .secondary
        case .working: return .accentColor
        }
    }
}
