//
//  CloudKitCommunityTransportQueueingTests+LostAnswer.swift
//  OpenHikesTests
//
//  The first of an upload's two saves, when what became of it is not known.
//

import CloudKit
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

extension CloudKitCommunityTransportQueueingTests {
    /// Uploads one draft of the kind asked for, and says the name it carried.
    private func upload(
        _ upload: Upload,
        through transport: CloudKitCommunityTransport
    ) async throws -> (name: String, result: Result<String, any Error>) {
        let scratch = try UploadFolder()
        switch upload {
        case .photos:
            let draft = try photoDraft(in: scratch)
            return (draft.submissionID, await Self.result { try await transport.submitPhotos(draft) })
        case .route:
            let draft = routeDraft(in: scratch)
            return (draft.submissionID, await Self.result { try await transport.submit(draft) })
        }
    }

    /// A database that answers the upload's own save with `code`.
    private func refusing(_ upload: Upload, with code: CKError.Code) -> ScriptedCommunityDatabase {
        let database = ScriptedCommunityDatabase()
        let recordType = switch upload {
        case .photos: CommunitySchema.photoSubmissionType
        case .route: CommunitySchema.submissionType
        }
        database.refuseSaves(of: recordType, with: CKError(code))
        return database
    }

    private static func result(of upload: () async throws -> String) async -> Result<String, any Error> {
        do {
            return .success(try await upload())
        } catch {
            return .failure(error)
        }
    }

    /// The hike holds that name before the upload begins, so a record saved
    /// under any other would be lost with its answer.
    @Test("an upload is saved under the name its draft carries", arguments: Upload.allCases)
    func uploadIsSavedUnderTheDraftsName(kind: Upload) async throws {
        let database = ScriptedCommunityDatabase()

        let sent = try await upload(kind, through: database.transport)

        #expect(try sent.result.get() == sent.name)
        #expect(database.saved.first?.recordName == sent.name)
    }

    @Test(
        "an upload whose answer is lost says that it may have landed",
        arguments: Upload.allCases,
        CommunityUploadAnswerTests.unknown
    )
    func lostAnswerIsNotARefusal(kind: Upload, code: CKError.Code) async throws {
        let database = refusing(kind, with: code)

        let sent = try await upload(kind, through: database.transport)

        #expect(throws: CommunityUnansweredUpload.self) { try sent.result.get() }
        #expect(database.saved.map(\.recordName) == [sent.name], "and no notice is tried for it")
    }

    @Test(
        "an upload that was turned down stays an ordinary failure",
        arguments: Upload.allCases,
        CommunityUploadAnswerTests.notSaved
    )
    func refusalIsNotALostAnswer(kind: Upload, code: CKError.Code) async throws {
        let database = refusing(kind, with: code)

        let sent = try await upload(kind, through: database.transport)

        #expect(throws: CommunityFailure.self) { try sent.result.get() }
        #expect(database.saved.map(\.recordName) == [sent.name])
    }
}
