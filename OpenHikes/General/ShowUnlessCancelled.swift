//
//  ShowUnlessCancelled.swift
//  OpenHikes
//

/// Hands `show` what a view's `.task(id:)` has loaded, unless that task was
/// cancelled meanwhile.
///
/// SwiftUI starts the next task without waiting for the one it cancelled, and
/// an image decode or a PhotoKit request runs to its end regardless. So an
/// older answer can come back after the newer one is drawn, and would stay.
///
/// It takes the answer and not the load, so that it has nowhere to suspend:
/// SwiftUI cancels on the main actor, and nothing there comes between the
/// question and the write.
@MainActor
func showUnlessCancelled<Answer>(_ answer: Answer, show: (Answer) -> Void) {
    guard !Task.isCancelled else { return }
    show(answer)
}
