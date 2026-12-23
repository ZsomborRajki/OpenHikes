//
//  CloudSyncSettings.swift
//  OpenHikes
//
//  iCloud sync in Settings: the row that says what it is doing, and the page
//  with the switch. The row carries the status, so that a problem is seen
//  without opening anything. The page's status is wordy on purpose, because
//  "Sync Off" alone does not say whether to sign into iCloud, flip a switch or
//  wait.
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
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CloudSyncSettings.title)
            .accessibilityValue(sync.status.title)
        }
        .accessibilityIdentifier("settings-icloud")
    }
}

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
                // "Photos" for brevity: where and when each was taken does
                // sync, and another device shows the picture as unavailable.
                // See ``PhotoUnavailability``.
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
        // One element, or the explanation would sound like an unrelated second
        // item.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sync.status.title)
        .accessibilityValue(sync.status.detail)
        .accessibilityIdentifier("cloud-sync-status")
    }
}

/// The cloud that stands for how sync is. Sized by the font it is given.
private struct CloudSyncStatusSymbol: View {
    let status: CloudSyncStatus

    var body: some View {
        Image(systemName: symbolName)
            .foregroundStyle(symbolStyle)
            .accessibilityHidden(true)
    }

    private var symbolName: String {
        // Ahead of the account, because a launch that never mirrors leaves the
        // account unresolved, which is no warning to raise.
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
        // Not the accent color of a finished pass, and not orange, because
        // there is nothing to fix.
        case .retrying: return .secondary
        case .working: return .accentColor
        }
    }
}
