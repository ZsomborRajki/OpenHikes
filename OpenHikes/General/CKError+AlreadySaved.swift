//
//  CKError+AlreadySaved.swift
//  OpenHikes
//

import CloudKit

nonisolated extension CKError {
    /// A save with no change tag is assumed to get `serverRecordChanged` for
    /// a taken name. This has not been observed against a container.
    static func isAlreadySaved(_ error: any Error, recordID: CKRecord.ID) -> Bool {
        guard let ckError = error as? CKError else { return false }
        switch ckError.code {
        case .serverRecordChanged:
            return true
        case .partialFailure:
            let inner = ckError.partialErrorsByItemID?[recordID] as? CKError
            return inner?.code == .serverRecordChanged
        default:
            return false
        }
    }
}
