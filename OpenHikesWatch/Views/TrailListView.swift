//
//  TrailListView.swift
//  OpenHikesWatch
//
//  The hiker's trails, as the phone last described them. The ones sent from the
//  phone come first, whatever their age, because they are kept here to open out
//  of its range. The newest hikes follow, less those.
//

import Foundation
import OpenHikesShared
import SwiftUI

struct TrailListView: View {
    // periphery:ignore - read only as `$tab`, handed to the row below.
    @Binding var tab: WatchRootView.Tab

    @Environment(WatchModel.self) private var model

    var body: some View {
        List {
            InterruptedHikeRow(tab: $tab)
            if model.library.hikes.isEmpty, model.library.sent.isEmpty {
                emptyState
                if model.queuedWalkCount > 0 { queuedFooter }
            } else {
                if !model.library.sent.isEmpty {
                    Section("Sent from iPhone") {
                        rows(model.library.sent)
                    }
                }
                Section {
                    rows(model.library.unsentHikes)
                    if model.queuedWalkCount > 0 { queuedFooter }
                }
            }
        }
        .navigationTitle("Trails")
    }

    private func rows(_ hikes: [SharedHikeSummary]) -> some View {
        ForEach(hikes) { hike in
            // The destination asks for the trail, so one opened from anywhere
            // asks the same way.
            NavigationLink(
                value: WatchTrailDestination(hikeID: hike.id, name: hike.name)
            ) {
                TrailRow(hike: hike)
            }
        }
    }

    /// Three absences, three sentences: a phone never in range is waited for,
    /// an empty library is not, and without the companion app there is nothing
    /// at all.
    @ViewBuilder private var emptyState: some View {
        if !model.link.isCompanionInstalled {
            ContentUnavailableView(
                "No OpenHikes on Your iPhone",
                systemImage: "iphone.slash",
                description: Text("Install OpenHikes on the iPhone paired with this watch to send trails across.")
            )
        } else if model.library.sentAt == .distantPast {
            // In range the watch has already asked and is waiting. Out of
            // range, bringing the phone closer is what helps.
            ContentUnavailableView(
                "Waiting for Your iPhone",
                systemImage: "antenna.radiowaves.left.and.right",
                description: Text(
                    model.link.isReachable
                        ? String(localized: "Asking your iPhone for your trails…")
                        : String(localized: """
                            Bring your iPhone nearby, with OpenHikes installed, to send your trails over.
                            """)
                )
            )
        } else {
            ContentUnavailableView(
                "No Trails Yet",
                systemImage: "map",
                description: Text("Import a GPX file or record a hike on your iPhone, and it will appear here.")
            )
        }
    }

    private var queuedFooter: some View {
        Label {
            // "1 hike" is the catalog's plural variation.
            Text("\(model.queuedWalkCount) hikes waiting for your iPhone")
            .font(.footnote)
        } icon: {
            Image(systemName: "arrow.up.circle")
        }
        .foregroundStyle(.secondary)
    }
}

/// The way to the question an interrupted hike is waiting on, and nothing when
/// there is none. A view of its own, so that the list does not read the
/// recorder's phase.
private struct InterruptedHikeRow: View {
    @Binding var tab: WatchRootView.Tab

    @Environment(WatchModel.self) private var model

    var body: some View {
        if isAsked {
            Button {
                tab = .record
            } label: {
                Label("A hike was interrupted — see Record", systemImage: "exclamationmark.arrow.circlepath")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    /// Not while the phone records: the Record tab shows that recording, and
    /// not the question.
    private var isAsked: Bool {
        switch model.recorder.phase {
        case .interrupted, .unreadableJournal: !model.isPhoneRecording
        case .idle, .preparing, .recording, .paused, .saving, .checkingJournal, .saved, .unsaved, .failed: false
        }
    }
}

/// One trail, as a row, and one accessibility element.
private struct TrailRow: View {
    let hike: SharedHikeSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hike.name)
                .font(.headline)
                .lineLimit(2)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel(spokenSubtitle)
        }
        .accessibilityElement(children: .combine)
    }

    private var day: String { hike.date.formatted(date: .abbreviated, time: .omitted) }

    private var subtitle: String {
        "\(day) · \(WidgetFormat.length(meters: hike.distanceMeters))"
    }

    private var spokenSubtitle: String {
        "\(day), \(WidgetFormat.length(meters: hike.distanceMeters, width: .wide))"
    }
}
