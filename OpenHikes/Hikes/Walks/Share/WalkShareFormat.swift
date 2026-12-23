//
//  WalkShareFormat.swift
//  OpenHikes
//
//  The share card's shape: a story's 9:16, a feed's 4:5 or a square, the same
//  from every device. Only a ratio: the editor draws the card at whatever
//  size fits, and the export at ``pixelWidth`` across.
//

import CoreGraphics
import Foundation

/// The raw values are kept in the saved layout
/// (`SettingsKey.walkShareLayout`), so they are a storage contract.
nonisolated enum WalkShareFormat: String, CaseIterable, Codable, Sendable {
    case portrait = "portrait"
    case square = "square"
    case story = "story"

    /// Tallest first, which is also the card a hiker who never chooses gets.
    static let pickerOrder: [Self] = [.story, .portrait, .square]

    /// In pixels, whatever the shape: what a story or a feed shows full width.
    static let pixelWidth: CGFloat = 1080

    /// Width over height.
    var aspect: CGFloat {
        switch self {
        case .story: 9.0 / 16.0
        case .portrait: 4.0 / 5.0
        case .square: 1
        }
    }

    /// Figures, the same in every language, so never catalogued.
    var ratio: String {
        switch self {
        case .story: "9:16"
        case .portrait: "4:5"
        case .square: "1:1"
        }
    }

    /// For VoiceOver, which would read a bare ratio as a time of day.
    var name: LocalizedStringResource {
        switch self {
        case .story: "Story"
        case .portrait: "Portrait"
        case .square: "Square"
        }
    }

    var pixelSize: CGSize {
        CGSize(width: Self.pixelWidth, height: (Self.pixelWidth / aspect).rounded())
    }

    /// Zero for a room with no size yet.
    func cardSize(fitting available: CGSize) -> CGSize {
        guard available.width > 0, available.height > 0 else { return .zero }
        let width = min(available.width, available.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }
}
