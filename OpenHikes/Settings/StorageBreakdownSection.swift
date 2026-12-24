//
//  StorageBreakdownSection.swift
//  OpenHikes
//
//  The top of the storage page: the total, a bar divided the way the Settings
//  app divides a device's storage, and the four amounts the bar is made of.
//  The bar says nothing a row does not, and is hidden from VoiceOver.
//
//  The photographs have no "clear" beside them, because a photo is the one
//  thing here that cannot be fetched again.
//

import SwiftUI

struct StorageBreakdownSection: View {
    /// `nil` until measured, and again while a delete is under way.
    let usage: TileCache.DiskUsage?
    /// `nil` until measured.
    let photoBytes: Int64?
    /// What the downloaded countries take on the disk; `nil` until measured,
    /// and where it cannot be.
    let countryBytes: Int64?
    /// `false` where the saved hikes could not be opened. Only the downloaded
    /// countries can be told apart without them, so no other figure is coming.
    let isMeasurable: Bool

    var body: some View {
        Section {
            summary(of: breakdown)
            OfflineCountriesStorageRow(marker: StorageBreakdown.Part.offlineMaps.color, bytes: countryBytes)
            row(.hikeMaps, bytes: usage?.claimed)
            row(.photos, bytes: photoBytes)
            row(.mapCache, bytes: usage?.unclaimed)
        }
    }

    /// Every amount, once every amount is known, so that the total is always
    /// what the rows under it add up to.
    private var breakdown: StorageBreakdown? {
        guard let usage, let photoBytes, let countryBytes else { return nil }
        return StorageBreakdown(
            offlineMaps: countryBytes,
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
                Text(figure(breakdown?.total))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            StorageBar(breakdown: breakdown)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("On This Device")
        .accessibilityValue(spokenFigure(breakdown?.total))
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
            Text(figure(bytes))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(part.title)
        .accessibilityValue(spokenFigure(bytes))
    }

    private func figure(_ bytes: Int64?) -> String {
        bytes?.fileSizeText ?? (isMeasurable ? "…" : "—")
    }

    /// Words for the two placeholders, which a screen reader has no way to
    /// interpret.
    private func spokenFigure(_ bytes: Int64?) -> String {
        bytes?.fileSizeText ?? (isMeasurable ? String(localized: "Measuring") : String(localized: "Not available"))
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
    var title: LocalizedStringKey {
        switch self {
        case .offlineMaps: "Offline Maps"
        case .hikeMaps: "Maps Saved with Hikes"
        case .photos: "Photos"
        case .mapCache: "Map Cache"
        }
    }

    /// Told apart by more than hue, for every kind of color vision. The gray
    /// is the one that is the same in light and dark, because a lighter one
    /// all but vanished into a dark row.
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
        .accessibilityHidden(true)
    }
}
