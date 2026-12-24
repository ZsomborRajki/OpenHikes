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

extension View {
    /// Holds this screen's claim on a piece of the map for as long as it is up.
    ///
    /// Claimed on every appearance, because a screen pushed over this one makes
    /// it disappear, and the claim has to be back when that one pops.
    ///
    /// - Parameters:
    ///   - subject: What the claim says. A change to it while another screen
    ///     covers this one waits for the next appearance: this one has
    ///     disappeared already, and a claim it made then would be left standing
    ///     if the stack were emptied from there.
    ///   - attach: Claims for a screen this deep in the stack and answers the
    ///     token, or `nil` where there is nothing to claim yet.
    ///   - update: Tells the claim that stands of a change. Without it, a
    ///     change makes the claim anew.
    ///   - detach: Withdraws the claim.
    func screenClaim(
        on subject: some Equatable,
        attach: @escaping (_ depth: Int) -> Int?,
        update: ((_ token: Int) -> Void)? = nil,
        detach: @escaping (_ token: Int) -> Void
    ) -> some View {
        modifier(ScreenClaim(subject: subject, attach: attach, update: update, detach: detach))
    }
}

private struct ScreenClaim<Subject: Equatable>: ViewModifier {
    let subject: Subject
    let attach: (Int) -> Int?
    let update: ((Int) -> Void)?
    let detach: (Int) -> Void

    /// Apart from the token, which a screen that is up can still be without.
    @State private var isUp = false
    @State private var token: Int?
    @Environment(\.sheetDepth) private var depth

    func body(content: Content) -> some View {
        content
            .onAppear {
                isUp = true
                claim()
            }
            .onDisappear {
                isUp = false
                release()
            }
            .onChange(of: subject) {
                guard isUp else { return }
                if let token, let update { update(token) } else { claim() }
            }
    }

    private func claim() {
        // A screen SwiftUI appears twice without a disappear between holds one
        // claim, not two.
        release()
        token = attach(depth)
    }

    private func release() {
        guard let token else { return }
        detach(token)
        self.token = nil
    }
}
