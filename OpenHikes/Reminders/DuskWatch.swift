//
//  DuskWatch.swift
//  OpenHikes
//
//  Whether a followed trail will be finished after the light goes, and whether
//  that has already been said.
//
//  Civil dusk, at the crossing, by the owner's decision: dusk and not sunset,
//  because that is when there is too little light to walk by, and no margin,
//  because the estimate is already the hiker's own pace.
//
//  Once per walk, because the estimate moves back and forth across dusk as the
//  hiker speeds up and slows down. Nothing once dusk has passed, or where there
//  is none to cross, as in a polar summer.
//

import Foundation

nonisolated struct DuskWatch: Equatable {
    private(set) var hasReported = false

    /// Records one estimate, and answers whether the hiker should be told now.
    mutating func observed(finishAt: Date, civilDusk: Date?, now: Date) -> Bool {
        guard !hasReported, Self.endsAfterDusk(finishAt: finishAt, civilDusk: civilDusk, now: now) else {
            return false
        }
        hasReported = true
        return true
    }

    /// Whether dusk is still to come and the walk ends after it, said or not.
    static func endsAfterDusk(finishAt: Date, civilDusk: Date?, now: Date) -> Bool {
        guard let civilDusk else { return false }
        return now < civilDusk && finishAt > civilDusk
    }

    /// Called when the walk ends.
    mutating func reset() {
        hasReported = false
    }
}
