//
//  WalkShareFormat.swift
//  OpenHikes
//
//  The share card's shape: a story's 9:16, a feed's 4:5 or a square.
//
//  The card used to be the screen's shape, which is no shape a picture is
//  sent in: taller than a story on a phone, 3:4 on an iPad and landscape on a
//  phone turned on its side, so the same walk left three devices as three
//  pictures, and the app that received one cropped it. A format is the same
//  picture from every device, and the hiker's choice of where it is going.
//
//  The editor draws the card inset on black at whatever size fits, and the
//  export draws the same card at ``pixelWidth`` across, so nothing here is a
//  size in points — only the ratio.
//

import CoreGraphics
import Foundation

/// The raw values are kept in the saved layout (`SettingsKey.walkShareLayout`),
/// so they are a storage contract.
nonisolated enum WalkShareFormat: String, CaseIterable, Codable, Sendable {
    case portrait = "portrait"
    case square = "square"
    case story = "story"

    /// The order the editor offers them in: tallest first, which is also the
    /// card a hiker who never chooses gets.
    static let pickerOrder: [Self] = [.story, .portrait, .square]

    /// The exported picture's width in pixels, whatever its shape: what a
    /// story or a feed shows full width.
    static let pixelWidth: CGFloat = 1080

    /// Width over height.
    var aspect: CGFloat {
        switch self {
        case .story: 9.0 / 16.0
        case .portrait: 4.0 / 5.0
        case .square: 1
        }
    }

    /// The ratio as it is written on the editor's picker. Figures, the same
    /// in every language, so never catalogued.
    var ratio: String {
        switch self {
        case .story: "9:16"
        case .portrait: "4:5"
        case .square: "1:1"
        }
    }

    /// What VoiceOver calls the format, which would read a bare ratio as a
    /// time of day.
    var name: LocalizedStringResource {
        switch self {
        case .story: "Story"
        case .portrait: "Portrait"
        case .square: "Square"
        }
    }

    /// The exported picture's size in pixels.
    var pixelSize: CGSize {
        CGSize(width: Self.pixelWidth, height: (Self.pixelWidth / aspect).rounded())
    }

    /// The largest card of this shape that fits `available`, or nothing for
    /// a room with no size yet.
    func cardSize(fitting available: CGSize) -> CGSize {
        guard available.width > 0, available.height > 0 else { return .zero }
        let width = min(available.width, available.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }
}
