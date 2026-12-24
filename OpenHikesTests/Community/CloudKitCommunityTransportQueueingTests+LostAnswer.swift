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
        through writer: ScriptedRecordWriter
    ) async throws -> (name: String, result: Result<String, any Error>) {
        let scratch = try UploadFolder()
        let transport = CloudKitCommunityTransport(writer: writer)
        switch upload {
        case .photos:
            let draft = try photoDraft(in: scratch)
            return (draft.submissionID, await Self.result { try await transport.submitPhotos(draft) })
        case .route:
            let draft = routeDraft(in: scratch)
            return (draft.submissionID, await Self.result { try await transport.submit(draft) })
        }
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
        let writer = ScriptedRecordWriter()

        let sent = try await upload(kind, through: writer)

        #expect(try sent.result.get() == sent.name)
        #expect(writer.saved.first?.recordName == sent.name)
    }

    @Test(
        "an upload whose answer is lost says that it may have landed",
        arguments: Upload.allCases,
        CommunityUploadAnswerTests.unknown
    )
    func lostAnswerIsNotARefusal(kind: Upload, code: CKError.Code) async throws {
        let writer = ScriptedRecordWriter(script: [CKError(code)])

        let sent = try await upload(kind, through: writer)

        #expect(throws: CommunityUnansweredUpload.self) { try sent.result.get() }
        #expect(writer.saved.map(\.recordName) == [sent.name], "and no notice is tried for it")
    }

    @Test(
        "an upload that was turned down stays an ordinary failure",
        arguments: Upload.allCases,
        CommunityUploadAnswerTests.notSaved
    )
    func refusalIsNotALostAnswer(kind: Upload, code: CKError.Code) async throws {
        let writer = ScriptedRecordWriter(script: [CKError(code)])

        let sent = try await upload(kind, through: writer)

        #expect(throws: CommunityFailure.self) { try sent.result.get() }
        #expect(writer.saved.map(\.recordName) == [sent.name])
    }
}
