//
//  HapticMomentTests.swift
//  OpenHikesSharedTests
//

import SwiftUI
import Testing

@testable import OpenHikesShared

/// Holds the three tiers apart and the quiet two quiet. That anything was felt
/// cannot be asserted: nothing in a test process drives a Taptic Engine.
@Suite("Haptic moments")
struct HapticMomentTests {
    private static let walkMoments: [HapticMoment] = [
        .walkBegan, .trackingBegan, .walkPaused,
        .walkResumed, .walkSaved, .walkDiscarded, .walkFailed,
    ]

    private static let quietMoments: [HapticMoment] = [
        .outcomeSucceeded, .outcomeFailed, .targetHit, .pinDropped, .choiceChanged,
        .rowMoved, .snapped,
    ]

    @Test("Every moment belongs to exactly one tier")
    func everyMomentIsTiered() {
        let tiered = Set(Self.walkMoments).union(Self.quietMoments)
        #expect(tiered.count == Self.walkMoments.count + Self.quietMoments.count)
        #expect(tiered == Set(HapticMoment.allCases))
    }

    /// `SensoryFeedback` is opaque, so this asserts by *inequality* against the
    /// announcing patterns rather than by reading an intensity back out.
    @Test("The quiet tiers never reach for an announcement")
    func quietTiersStayQuiet() {
        let announcements: [SensoryFeedback] = [
            .success, .warning, .error, .start, .stop,
        ]
        for moment in Self.quietMoments {
            for announcement in announcements {
                #expect(
                    moment.feedback != announcement,
                    "\(moment.rawValue) is in a quiet tier and must not announce"
                )
            }
        }
    }

    /// Pause against resume is the pair a hiker reads through a sleeve.
    @Test("Opposed moments are distinguishable")
    func opposedMomentsDiffer() {
        #expect(HapticMoment.walkPaused.feedback != HapticMoment.walkResumed.feedback)
        #expect(HapticMoment.walkSaved.feedback != HapticMoment.walkDiscarded.feedback)
        #expect(HapticMoment.walkSaved.feedback != HapticMoment.walkFailed.feedback)
        #expect(
            HapticMoment.outcomeSucceeded.feedback != HapticMoment.outcomeFailed.feedback
        )
    }

    /// On purpose: see ``HapticMoment/feedback``.
    @Test("Resuming feels like starting, deliberately")
    func resumingSharesStarting() {
        #expect(HapticMoment.walkResumed.feedback == HapticMoment.walkBegan.feedback)
    }

    /// The two arrive seconds apart, and a second knock of equal weight reads
    /// as a stutter.
    @Test("The first fix is quieter than the tap that asked for it")
    func trackingIsQuieterThanBeginning() {
        #expect(HapticMoment.trackingBegan.feedback != HapticMoment.walkBegan.feedback)
        #expect(HapticMoment.trackingBegan.feedback == .impact(weight: .light))
    }

    /// The soft knock of ``HapticMoment/targetHit`` cannot be felt under a
    /// pressing thumb.
    @Test("A dropped pin is felt through the pressing thumb")
    func pinDropIsFirmerThanATap() {
        #expect(HapticMoment.pinDropped.feedback != HapticMoment.targetHit.feedback)
        #expect(HapticMoment.pinDropped.feedback == .impact(weight: .medium))
    }
}
