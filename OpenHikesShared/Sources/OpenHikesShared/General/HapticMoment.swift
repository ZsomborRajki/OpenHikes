//
//  HapticMoment.swift
//  OpenHikesShared
//
//  What the app says through the Taptic Engine, named by the moment rather
//  than by the buzz, so that ``HapticMoment/feedback`` alone decides how
//  strong each one is.
//
//  Three tiers. The cases are alphabetical (`sorted_enum_cases`), so each
//  names its own, and the switches group them.
//
//  - **The walk** is the only tier that interrupts, because the phone is in a
//    pocket and the watch under a sleeve. Those are the system's own
//    full-weight patterns.
//  - **An outcome that settled** is one the hiker is looking at, so it is a
//    soft impact and never `.success` or `.error`, which read as an
//    announcement.
//  - **Texture** answers a gesture that could have missed. Lighter again, and
//    never more than one per gesture.
//
//  There is no settings switch, because iOS has one that both APIs honour.
//

import SwiftUI
// `canImport(UIKit)` is true on watchOS, where every feedback generator in it
// is unavailable, so the platform has to be named as well.
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

/// One thing the app can say through the Taptic Engine: ``feedback`` for
/// SwiftUI, and ``play()`` for the code that has no view to hang a modifier
/// on.
public enum HapticMoment: String, CaseIterable, Equatable, Sendable {
    /// *Texture.* One of a small set of choices was picked.
    case choiceChanged = "choiceChanged"
    /// *An outcome that settled,* and did not work.
    case outcomeFailed = "outcomeFailed"
    /// *An outcome that settled.* Something the hiker asked for and waited on
    /// has finished, and worked.
    case outcomeSucceeded = "outcomeSucceeded"
    /// *Texture,* at full weight. A press and hold dropped a pin. It arrives
    /// while the finger is still down and says the press was long enough, so
    /// it has to get through a thumb pressing on the glass.
    case pinDropped = "pinDropped"
    /// *Texture.* A dragged row was let go in its new place.
    case rowMoved = "rowMoved"
    /// *Texture.* A dragged box came onto a line it can sit on.
    case snapped = "snapped"
    /// *Texture.* A tap that could have missed, and did not — a drawn route,
    /// a pin.
    case targetHit = "targetHit"
    /// *The walk.* The first fix the recorder accepted. ``walkBegan`` says the
    /// tap landed; this says the walk is being recorded, which can be a while
    /// later.
    case trackingBegan = "trackingBegan"
    /// *The walk.* A recording or a trail walk was asked to start.
    case walkBegan = "walkBegan"
    /// *The walk.* It was thrown away at the hiker's asking.
    case walkDiscarded = "walkDiscarded"
    /// *The walk.* It could not be started, continued or kept.
    case walkFailed = "walkFailed"
    /// *The walk.* It stopped being drawn, without ending.
    case walkPaused = "walkPaused"
    /// *The walk.* …and started again.
    case walkResumed = "walkResumed"
    /// *The walk.* It is written down and kept.
    case walkSaved = "walkSaved"
}

public extension HapticMoment {
    /// How hard the two quiet tiers hit: every settled outcome shares one
    /// figure and every texture moment the other.
    enum Intensity {
        public static let settled = 0.5
        public static let texture = 0.4
    }

    /// What SwiftUI plays for this moment.
    var feedback: SensoryFeedback {
        switch self {
        // MARK: The walk

        // The framework's own words for an activity that began or ended. A
        // resume shares `.start`, because a third pattern could not be told
        // from the first.
        case .walkBegan, .walkResumed: .start
        case .walkPaused: .stop
        // Lighter than `.walkBegan`: it arrives on its own, seconds after a
        // tap, and a second full-weight knock would read as a stutter.
        case .trackingBegan: .impact(weight: .light)
        case .walkSaved: .success
        case .walkDiscarded: .warning
        case .walkFailed: .error

        // MARK: An outcome that settled

        case .outcomeSucceeded:
            .impact(flexibility: .soft, intensity: Intensity.settled)
        // Rigid rather than soft, so a hiker can tell a refusal from an
        // acceptance without the volume of `.error`.
        case .outcomeFailed:
            .impact(flexibility: .rigid, intensity: Intensity.settled)

        // MARK: Texture

        case .targetHit:
            .impact(flexibility: .soft, intensity: Intensity.texture)
        // Full intensity on purpose, and still one impact, not a pattern.
        case .pinDropped: .impact(weight: .medium)
        case .choiceChanged: .selection
        case .rowMoved:
            .impact(flexibility: .solid, intensity: Intensity.texture)
        case .snapped: .alignment
        }
    }
}

#if canImport(UIKit) && !os(watchOS)
public extension HapticMoment {
    /// Plays this moment from code that has no SwiftUI view to hang
    /// ``SwiftUICore/View/sensoryFeedback(_:trigger:)`` on: the map's UIKit
    /// side, and `async` handlers, where a trigger would be a `@State` that
    /// invalidates its view.
    ///
    /// A second switch over the same cases, because `SensoryFeedback` cannot
    /// be taken apart. No test can compare the two, since `swift test` runs on
    /// macOS, where this extension does not exist. Keep them in the same
    /// order, so that a disagreement shows by reading.
    @MainActor
    func play() {
        switch self {
        case .walkBegan, .walkResumed:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        // Not `.medium` as well: UIKit has no `.start` and `.stop`, and pause
        // against resume is the pair a hiker reads through a sleeve.
        case .walkPaused:
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        case .trackingBegan:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .walkSaved:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .walkDiscarded:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .walkFailed:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .outcomeSucceeded:
            UIImpactFeedbackGenerator(style: .soft)
                .impactOccurred(intensity: Intensity.settled)
        case .outcomeFailed:
            UIImpactFeedbackGenerator(style: .rigid)
                .impactOccurred(intensity: Intensity.settled)
        case .targetHit:
            UIImpactFeedbackGenerator(style: .soft)
                .impactOccurred(intensity: Intensity.texture)
        case .pinDropped:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        // The nearest UIKit has to a dragged thing meeting a guide.
        case .choiceChanged, .snapped:
            UISelectionFeedbackGenerator().selectionChanged()
        case .rowMoved:
            UIImpactFeedbackGenerator(style: .medium)
                .impactOccurred(intensity: Intensity.texture)
        }
    }
}
#endif
