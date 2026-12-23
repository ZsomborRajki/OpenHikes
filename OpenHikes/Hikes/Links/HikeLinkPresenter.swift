//
//  HikeLinkPresenter.swift
//  OpenHikes
//
//  What *Share Link* puts up once the link is made: the system share sheet, or
//  an alert saying why there is none.
//
//  Through UIKit, because the link can arrive while the *Share* menu is still
//  closing, and SwiftUI drops a presentation asked for then, measured on iOS
//  27.2. Here one waits for whatever is in flight on its transition
//  coordinator, never on a duration.
//

#if canImport(UIKit)
import LinkPresentation
import UIKit

@MainActor
final class HikeLinkPresenter {
    /// The request is told when the hiker closes it.
    func show(_ request: HikeLinkRequest) {
        switch request.stage {
        case .ready:
            // Only to a hiker still here: a link that lands in the background
            // is kept on the hike, and shown nowhere.
            guard UIApplication.shared.applicationState == .active,
                  let link = request.handOut(), let url = URL(string: link)
            else {
                request.close()
                return
            }
            present(shareSheet(for: url, titled: request.linkTitle, anchor: request.anchor) { request.close() })
        case .failed(let failure):
            present(Self.failureAlert(failure) { request.close() })
        case .idle, .creating, .confirmingStop:
            break
        }
    }

    private func shareSheet(
        for url: URL,
        titled title: String,
        anchor: CGRect,
        close: @escaping () -> Void
    ) -> UIViewController {
        let sheet = UIActivityViewController(
            activityItems: [HikeLinkActivityItem(url: url, title: title)],
            applicationActivities: nil
        )
        sheet.completionWithItemsHandler = { _, _, _, _ in close() }
        // The tile's frame in the view hosting it, which is the view of
        // whatever is on top when the sheet comes up.
        sheet.popoverPresentationController?.sourceRect = anchor
        return sheet
    }

    private static func failureAlert(_ failure: HikeLinkFailure, close: @escaping () -> Void) -> UIAlertController {
        let alert = UIAlertController(
            title: failure.errorDescription,
            message: failure.recoverySuggestion,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel) { _ in close() })
        return alert
    }

    /// Over whatever is on top, once nothing is coming or going there.
    private func present(_ controller: UIViewController) {
        guard let top = Self.topViewController() else { return }
        if let coordinator = top.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.present(controller) }
            return
        }
        controller.popoverPresentationController?.sourceView = top.view
        top.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

/// The link, with the hike's name over it in the share sheet's header.
private final class HikeLinkActivityItem: NSObject, UIActivityItemSource {
    private let url: URL
    private let title: String

    init(url: URL, title: String) {
        self.url = url
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_: UIActivityViewController) -> Any {
        url
    }

    func activityViewController(_: UIActivityViewController, itemForActivityType _: UIActivity.ActivityType?) -> Any? {
        url
    }

    func activityViewController(
        _: UIActivityViewController,
        subjectForActivityType _: UIActivity.ActivityType?
    ) -> String {
        title
    }

    func activityViewControllerLinkMetadata(_: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.originalURL = url
        metadata.url = url
        metadata.title = title
        return metadata
    }
}
#endif
