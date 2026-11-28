//
//  StorageBreakdownSection.swift
//  OpenHikes
//
//  The top of the storage page: the total, a bar divided the way the Settings
//  app divides a device's storage, and the four amounts the bar is made of.
//
//  One bar because the four rows were four figures a hiker had to add up to
//  learn what the app takes. Each row carries the dot of its segment, so the
//  bar needs no legend, and each still reads its name and its amount as one
//  element: the bar itself says nothing a row does not, and is hidden from
//  VoiceOver.
//
//  The photographs are read-only here, deliberately: a photo is the one thing
//  in this app that cannot be re-fetched, so there is no "clear" beside it.
//  It is listed because it was the only sizeable thing the app wrote to disk
//  with no number anywhere in the UI.
//

import SwiftUI

struct StorageBreakdownSection: View {
    /// For what the downloaded countries take, which their own index knows.
    /// From the environment, as ``OfflineCountriesSettingsRow`` reads it, so
    /// the page takes no input for it; a preview, which has no model, counts
    /// none.
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    /// `nil` until measured, and again while a delete is under way.
    let usage: TileCache.DiskUsage?
    /// `nil` until measured.
    let photoBytes: Int64?

    var body: some View {
        Section {
            summary(of: breakdown)
            OfflineCountriesSettingsRow(marker: StorageBreakdown.Part.offlineMaps.color)
            row(.hikeMaps, bytes: usage?.claimed)
            row(.photos, bytes: photoBytes)
            row(.mapCache, bytes: usage?.unclaimed)
        } footer: {
            if let quota = DurableTileQuota.all.first {
                // Named rather than described in general terms: a ceiling
                // that isn't the phone's free space needs to say whose it
                // is, or it reads as a bug. And the styles are listed,
                // because one figure covering two of them is the part
                // nobody would guess.
                Text("""
                The \(quota.holder) license allows \(Self.byteText(quota.byteLimit)) of saved maps \
                on this device, shared by \(quota.providers.map(\.name).formatted(.list(type: .and))). \
                Other map styles have no limit.
                """)
            }
        }
    }

    /// Every amount, once every amount is known. A total of three figures
    /// and a guess would be a number the rows under it do not add up to.
    private var breakdown: StorageBreakdown? {
        guard let usage, let photoBytes else { return nil }
        return StorageBreakdown(
            offlineMaps: appModel?.offlineCountries.installedByteCount ?? 0,
            hikeMaps: usage.claimed,
            photos: photoBytes,
            mapCache: usage.unclaimed
        )
    }

    private func summary(of breakdown: StorageBreakdown?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("On This Device")
                    .font(.headline)
                Spacer()
                Text(breakdown.map { Self.byteText($0.total) } ?? "…")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            StorageBar(breakdown: breakdown)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("On This Device")
        // "…" is a placeholder a screen reader has no way to interpret.
        .accessibilityValue(breakdown.map { Self.byteText($0.total) } ?? String(localized: "Measuring"))
        .accessibilityIdentifier("storage-total")
    }

    private func row(_ part: StorageBreakdown.Part, bytes: Int64?) -> some View {
        HStack {
            Label {
                Text(part.title)
            } icon: {
                StorageMarker(color: part.color)
            }
            Spacer()
            Text(bytes.map(Self.byteText) ?? "…")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(part.title)
        .accessibilityValue(bytes.map(Self.byteText) ?? String(localized: "Measuring"))
    }

    /// `nonisolated`: passed as a bare function reference to `Optional.map`,
    /// which (unlike a closure literal) doesn't inherit the view's actor
    /// isolation. Doesn't touch any actor-isolated state, so this is safe.
    nonisolated private static func byteText(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}

/// The dot a row wears to say which segment of the bar is its own.
struct StorageMarker: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 10, height: 10)
            .accessibilityHidden(true)
    }
}

extension StorageBreakdown.Part {
    /// Keys, so the names reach the String Catalog.
    ///
    /// *Maps Saved with Hikes* was *Saved for offline*, in a row directly
    /// over *Offline Maps*, and the two read as one thing said twice.
    var title: LocalizedStringKey {
        switch self {
        case .offlineMaps: "Offline Maps"
        case .hikeMaps: "Maps Saved with Hikes"
        case .photos: "Photos"
        case .mapCache: "Map Cache"
        }
    }

    /// Told apart by more than hue: the accent is dark, the blue and the
    /// orange are far from it and from each other for every kind of color
    /// vision, and the cache is a gray, as what the system may take back.
    /// The gray is the one that is the same in light and dark: a lighter
    /// one all but vanished into a dark row.
    var color: Color {
        switch self {
        case .offlineMaps: .accentColor
        case .hikeMaps: .blue
        case .photos: .orange
        case .mapCache: .gray
        }
    }
}

/// The bar: one segment a part, as wide as ``StorageBreakdown/share(of:)``
/// says, on an empty track until everything is measured.
private struct StorageBar: View {
    let breakdown: StorageBreakdown?

    private static let height: CGFloat = 12
    private static let gap: CGFloat = 2

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: Self.gap) {
                if let breakdown {
                    let drawn = StorageBreakdown.Part.allCases.filter { breakdown.bytes(of: $0) > 0 }
                    // The gaps come out of the width first, so the segments
                    // and the gaps between them fill the track exactly.
                    let width = proxy.size.width - Self.gap * CGFloat(max(drawn.count - 1, 0))
                    ForEach(drawn, id: \.self) { part in
                        part.color
                            .frame(width: max(width * breakdown.share(of: part), 0))
                    }
                }
            }
        }
        .frame(height: Self.height)
        .background(Color(uiColor: .systemGray5))
        .clipShape(.capsule)
        // The rows under it say every amount; the bar is the same four
        // figures as a picture.
        .accessibilityHidden(true)
    }
}
