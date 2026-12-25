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
enum HikeLinkPresenter {
    /// The request is told when the hiker closes it.
    static func show(_ request: HikeLinkRequest) {
        let controller: UIViewController
        switch request.stage {
        case .ready, .failed:
            guard UIApplication.shared.applicationState == .active, let top = topViewController() else {
                request.close()
                return
            }
            if let coordinator = top.transitionCoordinator {
                let retry = request.afterTransition(show)
                coordinator.animate(alongsideTransition: nil) { _ in retry() }
                return
            }
            if case .failed(let failure) = request.stage {
                controller = failureAlert(failure) { request.close() }
            } else {
                guard let link = request.handOut(), let url = URL(string: link) else {
                    request.close()
                    return
                }
                controller = shareSheet(for: url, titled: request.linkTitle, anchor: request.anchor) { request.close() }
            }
            controller.popoverPresentationController?.sourceView = top.view
            top.present(controller, animated: true)
        case .idle, .creating, .confirmingStop:
            break
        }
    }

    private static func shareSheet(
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
