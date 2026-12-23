//
//  CKError+PartialFailure.swift
//  OpenHikesTests
//

import CloudKit

nonisolated extension CKError {
    /// What CloudKit throws for a batch where some items failed: an outer
    /// error carrying each item's own, keyed by its ID. A suite that reads
    /// only the errors can key them by anything.
    static func partialFailure(_ errors: [AnyHashable: any Error]) -> CKError {
        CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: errors])
    }
}
