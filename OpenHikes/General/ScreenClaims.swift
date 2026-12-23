//
//  ScreenClaims.swift
//  OpenHikes
//
//  Which of the sheet's screens owns a piece of the map when more than one has
//  said *mine*: the deepest, and the newer of two at the same depth.
//
//  Not the last to appear: pushing a third screen onto the sheet's stack makes
//  the one two levels down appear again, after the new one has claimed. So a
//  claim carries how deep its screen is (``EnvironmentValues/sheetDepth``).
//
//  Every claim is kept until its own screen hands it back, so a pop hands the
//  map to the screen beneath without waiting for an `onAppear` SwiftUI may
//  already have spent.
//

import SwiftUI

struct ScreenClaims<Payload> {
    private struct Claim {
        let token: Int
        let depth: Int
        var payload: Payload
    }

    private var claims: [Claim] = []
    private var nextToken = 0

    /// Records a claim, and answers the token that updates or withdraws it.
    @discardableResult mutating func attach(_ payload: Payload, depth: Int) -> Int {
        nextToken += 1
        claims.append(Claim(token: nextToken, depth: depth, payload: payload))
        return nextToken
    }

    /// Replaces what a claim still standing says. Answers whether it stood.
    @discardableResult mutating func update(_ token: Int, _ change: (inout Payload) -> Void) -> Bool {
        guard let index = claims.firstIndex(where: { $0.token == token }) else { return false }
        change(&claims[index].payload)
        return true
    }

    /// Withdraws a claim. A token already withdrawn changes nothing.
    mutating func detach(_ token: Int) {
        claims.removeAll { $0.token == token }
    }

    /// The claim in force: the deepest, and the newest of those.
    var active: (token: Int, payload: Payload)? {
        claims.max { lhs, rhs in
            lhs.depth != rhs.depth ? lhs.depth < rhs.depth : lhs.token < rhs.token
        }
        .map { ($0.token, $0.payload) }
    }
}

// `nonisolated`, because `@Entry` writes its key as a type nested in this
// extension, which CodeQL's older Swift refuses in an unannotated one. See
// *Concurrency* in `AGENTS.md`.
nonisolated extension EnvironmentValues {
    /// How deep in the sheet's navigation stack a screen is: 0 for the sheet's
    /// own root, 1 for the first screen pushed. ``MapSheet`` sets it on every
    /// pushed screen.
    @Entry var sheetDepth = 0
}
