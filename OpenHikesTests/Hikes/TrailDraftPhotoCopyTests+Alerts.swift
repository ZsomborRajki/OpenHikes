//
//  TrailDraftPhotoCopyTests+Alerts.swift
//  OpenHikesTests
//
//  The failure notice must actually present each queued trail, including a
//  retry that fails while the previous alert is being dismissed.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

extension TrailDraftPhotoCopyTests {
    @Test("each trail's alert appears, and a refused retry can appear again")
    func queuedAlertsArePresented() async throws {
        let sandbox = PhotoStoreSandbox()
        let copy = TrailDraftPhotoCopy(
            store: sandbox.store,
            save: { _ in throw CocoaError(.fileWriteUnknown) }
        )
        let context = try Fixture.modelContext()
        let counter = BodyCounter()
        let window = try HostedWindow(AlertProbe(copy: copy, counter: counter))
        defer { window.dismiss() }
        await window.settle(until: "the alert host rendered") { counter.count > 0 }
        let before = counter.count

        let first = Fixture.hike(in: context, title: "First")
        await copy.attach(try Self.handOff(of: 1), along: first.route, to: first).value
        await window.settle(until: "the first trail's alert appeared") {
            window.message?.contains("First") == true
        }
        let firstAlert = window.alert
        let second = Fixture.hike(in: context, title: "Second")
        await copy.attach(try Self.handOff(of: 1), along: second.route, to: second).value
        #expect(window.alert === firstAlert, "a later failure must not replace an unanswered alert")

        copy.skip()
        await window.settle(until: "the second trail's alert appeared") {
            window.alert !== firstAlert && window.message?.contains("Second") == true
        }
        let secondAlert = window.alert

        await copy.retry()?.value
        await window.settle(until: "the refused retry's alert appeared again") {
            window.alert !== secondAlert && window.message?.contains("Second") == true
        }
        copy.skip()
        await window.settle(until: "the last alert closed") { window.alert == nil }
        #expect(counter.count == before, "photo failures must not rebuild the enclosing screen")
    }

    /// A save is answered from the *Name Your Trail* alert, so the copy can
    /// fail while that alert is still closing — and a picker or a sheet can
    /// be up by the time it does. `present` refuses both with a console line
    /// and never calls back.
    @Test("an alert goes over whatever the sheet has up, and waits out one closing")
    func alertsSurviveOtherPresentations() async throws {
        let sandbox = PhotoStoreSandbox()
        let copy = TrailDraftPhotoCopy(
            store: sandbox.store,
            save: { _ in throw CocoaError(.fileWriteUnknown) }
        )
        let context = try Fixture.modelContext()
        let window = try HostedWindow(AlertProbe(copy: copy, counter: BodyCounter()))
        defer { window.dismiss() }
        let blocker = UIViewController()
        blocker.modalPresentationStyle = .pageSheet
        await window.present(blocker)

        let covered = Fixture.hike(in: context, title: "Covered")
        await copy.attach(try Self.handOff(of: 1), along: covered.route, to: covered).value
        await window.settle(until: "the alert appeared over the sheet") {
            window.message?.contains("Covered") == true
        }
        #expect(window.alert?.presentingViewController === blocker)
        copy.skip()
        await window.settle(until: "the covering alert closed") { window.alert == nil }

        window.root?.dismiss(animated: true)
        let closing = Fixture.hike(in: context, title: "Closing")
        await copy.attach(try Self.handOff(of: 1), along: closing.route, to: closing).value
        await window.settle(until: "the alert appeared once the sheet had closed") {
            window.message?.contains("Closing") == true
        }
        #expect(window.alert?.presentingViewController === window.root)
        copy.skip()
        await window.settle(until: "the last alert closed") { window.alert == nil }
    }
}

private struct AlertProbe: View {
    let copy: TrailDraftPhotoCopy
    let counter: BodyCounter

    var body: some View {
        counter.record()
        return Text(verbatim: "Saved trail").trailDraftPhotoCopyAlert(copy)
    }
}

private extension HostedWindow {
    /// The alert on top of whatever else is presented.
    var alert: UIAlertController? {
        var top = root
        while let presented = top?.presentedViewController { top = presented }
        return top as? UIAlertController
    }
    var message: String? { alert?.message }

    func present(_ controller: UIViewController) async {
        await withCheckedContinuation { continuation in
            root?.present(controller, animated: false) { continuation.resume() }
        }
    }
}
