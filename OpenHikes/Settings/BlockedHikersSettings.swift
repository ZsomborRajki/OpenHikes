//
//  BlockedHikersSettings.swift
//  OpenHikes
//
//  The people this device has blocked, in Settings: the row that says how
//  many, and the page that says who they are and how to stop. A block is made
//  from somebody else's hike, a screen the hiker may never open again, so this
//  is the only way back from one.
//
//  An entry shows the name the hike was published under when it was blocked,
//  which is a label and not the key: see ``CommunityBlockList``.
//

import SwiftUI

/// *Blocked* on the settings menu, with how many there are.
struct BlockedHikersRow: View {
    let blocks: CommunityBlockList

    var body: some View {
        if !blocks.isEmpty {
            NavigationLink {
                BlockedHikersSettings(blocks: blocks)
            } label: {
                LabeledContent {
                    Text(blocks.authors.count, format: .number)
                } label: {
                    Label(BlockedHikersSettings.title, systemImage: "person.slash")
                }
            }
            .accessibilityIdentifier("settings-blocked")
        }
    }
}

struct BlockedHikersSettings: View {
    let blocks: CommunityBlockList

    @State private var isConfirmingUnblockAll = false

    /// *Blocked*, the word the terms and the privacy policy send a hiker to
    /// Settings to look for.
    static var title: String { String(localized: "Blocked") }

    var body: some View {
        Form {
            Section {
                ForEach(blocks.authors) { author in
                    row(author)
                }
                Button("Unblock Everyone", role: .destructive) {
                    isConfirmingUnblockAll = true
                }
                .accessibilityIdentifier("unblock-everyone")
            } footer: {
                Text("Their hikes and photos are hidden on this device only. To have something taken down, report it.")
            }
            .confirmationDialog(
                "Unblock everyone?",
                isPresented: $isConfirmingUnblockAll,
                titleVisibility: .visible
            ) {
                Button("Unblock Everyone", role: .destructive) { blocks.unblockAll() }
                Button("Cancel", role: .cancel) { /* intentionally empty */ }
            } message: {
                Text("Hikes from everyone on this list will appear again.")
            }
        }
        .navigationTitle(Self.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // The row that opened this page goes with the last entry.
        .dismiss(when: blocks.isEmpty)
    }

    private func row(_ author: CommunityBlockList.BlockedAuthor) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name(of: author))
                    .font(.body)
                Text("Blocked \(author.blockedAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // Who and when are one element, and the button is left outside it,
            // where a screen reader can reach it.
            .accessibilityElement(children: .combine)
            Spacer()
            Button("Unblock") { blocks.unblock(author.id) }
                .glassButtonStyle()
                .accessibilityLabel("Unblock \(name(of: author))")
                .accessibilityIdentifier("unblock-hiker")
        }
    }

    /// What the row calls them. A hiker may publish without a name, and the
    /// key is an opaque record name.
    private func name(of author: CommunityBlockList.BlockedAuthor) -> String {
        author.name.isEmpty
            ? String(localized: "Hiker who shared without a name")
            : author.name
    }
}
