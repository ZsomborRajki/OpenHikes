//
//  BlockedHikersSettings.swift
//  OpenHikes
//
//  The people this device has blocked, in Settings: the row that says how
//  many, and the page that says who they are and how to stop.
//
//  Views of their own for the reason ``CloudSyncSettings`` is: they hold
//  live state that changes while the sheet is open — an unblock is an edit to
//  a list the same screen is drawing — and the menu must not be rebuilt by
//  it.
//
//  **A block a hiker cannot see or undo is its own problem.** Blocking is
//  reached from a menu on somebody else's hike, which is a screen they may
//  never open again; without somewhere like this, a tap taken once would be
//  permanent and invisible, and a hiker who blocked the wrong person would
//  have no way back. So the entries are named, dated and individually
//  reversible, and the row is absent rather than empty when there is nothing
//  behind it — an empty *Blocked* in a settings menu invites the question of
//  what it is for from everybody who never used the community feature at
//  all.
//
//  What the page shows is the name the hike was published under at the
//  moment of blocking, which is a label rather than the key — see
//  ``CommunityBlockList`` for why a block is keyed on something the hiker did
//  not type.
//

import SwiftUI

/// *Blocked* on the settings menu, with how many there are.
struct BlockedHikersRow: View {
    let blocks: CommunityBlockList

    var body: some View {
        // Nothing to say to somebody who has never blocked anybody, and the
        // row is not a switch they might want to find.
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

/// The page: everyone blocked on this device, each with the way back.
struct BlockedHikersSettings: View {
    let blocks: CommunityBlockList

    @State private var isConfirmingUnblockAll = false

    /// *Blocked*, the word the terms and the privacy policy send a hiker to
    /// Settings to look for, in every language they are published in.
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
        // Back to the menu with the last unblock: the row that opened this
        // page goes with the list, and a page with nobody on it has nothing
        // to offer but the way out.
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
            // Who and when are one thing said about one person, the same
            // contract every composite row in the app keeps. The button is
            // deliberately left outside it: an action folded into a label is
            // one a screen reader cannot reach separately.
            .accessibilityElement(children: .combine)
            Spacer()
            Button("Unblock") { blocks.unblock(author.id) }
                .glassButtonStyle()
                .accessibilityLabel("Unblock \(name(of: author))")
                .accessibilityIdentifier("unblock-hiker")
        }
    }

    /// What the row calls them.
    ///
    /// A hiker may publish without a name, and an entry with a blank line
    /// where the name goes is one nobody can decide whether to undo. There is
    /// nothing truer to put here — the key is an opaque record name — so the
    /// row says what it knows.
    private func name(of author: CommunityBlockList.BlockedAuthor) -> String {
        author.name.isEmpty
            ? String(localized: "Hiker who shared without a name")
            : author.name
    }
}
