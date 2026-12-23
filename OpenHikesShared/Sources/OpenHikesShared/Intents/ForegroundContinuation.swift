//
//  ForegroundContinuation.swift
//  OpenHikesShared
//
//  Carrying an intent on in the app, on every release the app supports.
//
//  iOS 26 replaced `ForegroundContinuableIntent` with `supportedModes` and
//  `continueInForeground(_:alwaysConfirm:)`. An intent that hands off declares
//  both: the conformance lets the older call be written, and iOS 26 reads
//  `supportedModes`.
//
//  With either, the *same* `perform()` goes on once the app is in front, where
//  its next call can ask Core Location. `needsToContinueInForegroundError` runs
//  `perform()` again instead, which finds the same unanswered authorization.
//

import AppIntents

public extension ForegroundContinuableIntent {
    /// Asks the hiker to carry on in the app, and returns once it is in front.
    func askToContinueInForeground(_ dialog: IntentDialog) async throws {
        if #available(iOS 26.0, macOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            try await continueInForeground(dialog)
        } else {
            try await requestToContinueInForeground(dialog)
        }
    }
}
