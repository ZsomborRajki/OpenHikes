//
//  MapSheetCoversTests.swift
//  OpenHikesTests
//
//  What the Home Screen's quick action finds over the map sheet's contents
//  goes whole and in one call, and an alert waiting for an answer stays.
//

@testable import OpenHikes
import Testing
import UIKit

@MainActor
@Suite("Closing what is over the map sheet")
struct MapSheetCoversTests {
    private let window: HostedWindow
    private let contents = UIViewController()
    private let covers = MapSheetCovers()

    init() throws {
        window = try HostedWindow(controller: contents)
        let anchor = UIViewController()
        contents.addChild(anchor)
        contents.view.addSubview(anchor.view)
        anchor.didMove(toParent: contents)
        covers.anchor = anchor
    }

    private func present(_ controller: UIViewController, from presenter: UIViewController) async {
        await withCheckedContinuation { shown in
            presenter.present(controller, animated: false) { shown.resume() }
        }
    }

    @Test("a sheet and what it presents have both gone by the time it returns")
    func closesAStack() async {
        defer { window.dismiss() }
        let sheet = UIViewController()
        let picker = UIViewController()
        await present(sheet, from: contents)
        await present(picker, from: sheet)

        #expect(await covers.close() == false)

        #expect(contents.presentedViewController == nil)
        #expect(sheet.presentingViewController == nil)
        #expect(picker.presentingViewController == nil)
    }

    @Test("a sheet still coming up is waited for, and closed")
    func closesASheetOnItsWay() async {
        defer { window.dismiss() }
        contents.present(UIViewController(), animated: true)

        #expect(await covers.close() == false)

        #expect(contents.presentedViewController == nil)
    }

    @Test("an alert alone over the contents is left for its answer, and an action sheet is not")
    func leavesAnAlert() async {
        defer { window.dismiss() }
        let alert = UIAlertController(title: "Question", message: nil, preferredStyle: .alert)
        await present(alert, from: contents)

        #expect(await covers.close())
        #expect(contents.presentedViewController === alert)

        contents.dismiss(animated: false)
        await settleDelegateHop(until: "the alert has gone") { contents.presentedViewController == nil }
        let choices = UIAlertController(title: "Choices", message: nil, preferredStyle: .actionSheet)
        choices.popoverPresentationController?.sourceView = contents.view
        await present(choices, from: contents)

        #expect(await covers.close() == false)
        #expect(contents.presentedViewController == nil)
    }

    @Test("an alert is in front over a cover as well as alone, and a cover by itself is none")
    func seesAnAlertInFront() async {
        defer { window.dismiss() }
        #expect(!covers.isAlertInFront)
        let card = UIViewController()
        await present(card, from: contents)
        #expect(!covers.isAlertInFront)
        await present(UIAlertController(title: "Question", message: nil, preferredStyle: .alert), from: card)
        #expect(covers.isAlertInFront)
    }

    @Test("with nothing there it returns at once, whether or not the sheet is up")
    func nothingToClose() async {
        defer { window.dismiss() }
        #expect(await covers.close() == false)
        #expect(await MapSheetCovers().close() == false)
    }
}
