//
//  CommunityUploadAnswerTests.swift
//  OpenHikesTests
//
//  Which errors say that an upload was not saved. What is held is the side each
//  one is on: called *not saved* by mistake, an upload is sent twice and the
//  first copy stays public where nobody can find it.
//

import CloudKit
@testable import OpenHikes
import Testing

@Suite("Community upload answer")
struct CommunityUploadAnswerTests {
    private static let recordID = CKRecord.ID(recordName: "submission-7")

    nonisolated static let notSaved: [CKError.Code] = [
        .accountTemporarilyUnavailable, .assetFileModified, .assetFileNotFound, .assetNotAvailable,
        .badContainer, .badDatabase, .batchRequestFailed, .constraintViolation, .incompatibleVersion,
        .invalidArguments, .limitExceeded, .managedAccountRestricted, .missingEntitlement,
        .networkUnavailable, .notAuthenticated, .permissionFailure, .quotaExceeded, .referenceViolation,
        .requestRateLimited, .serverRejectedRequest, .unknownItem, .userDeletedZone, .zoneBusy,
        .zoneNotFound,
    ]

    nonisolated static let unknown: [CKError.Code] = [
        .internalError, .networkFailure, .operationCancelled, .partialFailure, .serverRecordChanged,
        .serverResponseLost, .serviceUnavailable,
    ]

    private func answer(_ error: any Error) -> CommunityUploadAnswer {
        CommunityUploadAnswer(error, savingUnder: Self.recordID)
    }

    @Test("a request that never left, or was turned down, saved nothing", arguments: notSaved)
    func refusalSavedNothing(code: CKError.Code) {
        #expect(answer(CKError(code)) == .notSaved)
    }

    @Test("a request that was lost or given up on may have been saved", arguments: unknown)
    func lostAnswerIsUnknown(code: CKError.Code) {
        #expect(answer(CKError(code)) == .unknown)
    }

    /// 9999 stands for a code from an SDK newer than this one.
    @Test("a code nobody has put on a side counts as unknown")
    func unnamedCodeIsUnknown() throws {
        let code = try #require(CKError.Code(rawValue: 9999))
        #expect(answer(CKError(code)) == .unknown)
    }

    @Test("an error from outside CloudKit counts as unknown")
    func foreignErrorIsUnknown() {
        #expect(answer(CancellationError()) == .unknown)
        #expect(answer(URLError(.timedOut)) == .unknown)
    }

    @Test("a partial failure is read by what it says of this record")
    func partialFailureIsReadByItsOwnRecord() {
        let refused: any Error = CKError(.quotaExceeded)
        let lost: any Error = CKError(.serverResponseLost)
        let other = CKRecord.ID(recordName: "submission-8")

        #expect(answer(CKError.partialFailure([Self.recordID: refused])) == .notSaved)
        #expect(answer(CKError.partialFailure([Self.recordID: lost])) == .unknown)
        #expect(answer(CKError.partialFailure([other: refused])) == .unknown)
    }
}
