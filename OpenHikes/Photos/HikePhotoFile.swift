//
//  HikePhotoFile.swift
//  OpenHikes
//
//  One of the hiker's photographs, on its way to the share sheet: the stored
//  file, byte for byte, its EXIF and the camera's GPS included. It may be the
//  only copy there is, and the hiker chooses who gets it. Publishing is what
//  strips one
//  (``HikePhotoStore/exportCopy(of:maxPixelSize:quality:named:into:)``).
//
//  **A Wikimedia Commons copy leaves with its credit written into the file, or
//  not at all.** Its license asks for the credit wherever the picture goes, and
//  the message sent beside a file does not reach AirDrop, Save to Files or an
//  app that takes only the file. See ``PhotoMetadataStamp/credited(_:with:)``.
//

import CoreTransferable
import Foundation
import UniformTypeIdentifiers

nonisolated struct HikePhotoFile: Transferable, Sendable {
    /// The stored file, which the system copies: the original is never offered.
    let source: URL
    let suggestedName: String
    /// What a Commons copy owes, and `nil` for every other photograph.
    var credit: CommonsPhotoCredit?

    /// The row is here and the file is not, which is ordinary for a photo added
    /// on another device: ``PhotoUnavailability/notOnThisDevice``.
    struct NotOnThisDevice: Error {}

    /// The credit could not be written into a Commons copy, so it is not sent.
    struct CreditNotWritten: Error {}

    /// The file and nothing beside it, for the reason ``HikeGPXFile`` gives.
    ///
    /// As `.image` and no concrete type, because this is declared once and the
    /// stored extension differs from photograph to photograph. The name carries
    /// the real one, which is what a receiver goes by.
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .image) { file in
            guard FileManager.default.fileExists(atPath: file.source.path) else {
                throw NotOnThisDevice()
            }
            guard let owed = file.credit else { return SentTransferredFile(file.source) }
            return SentTransferredFile(
                try await credited(file.source, with: owed, named: file.suggestedName)
            )
        }
        .suggestedFileName { $0.suggestedName }
    }
}

nonisolated extension HikePhotoFile {
    /// A credited copy of `source`, staged where a later share's purge sweeps
    /// it. `@concurrent`, because it reads a full-size photograph.
    @concurrent
    static func credited(
        _ source: URL,
        with credit: CommonsPhotoCredit,
        named name: String
    ) async throws -> URL {
        let directory = GPXExport.stagingDirectory
        StagedFiles.purge(in: directory, before: .now - StagedFiles.shareLifetime)
        return try stageCredited(
            source,
            with: credit,
            named: name,
            in: directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        )
    }

    /// Apart from the staging, so a suite can read what a share would send.
    ///
    /// - Throws: ``CreditNotWritten`` when the bytes cannot carry the credit.
    static func stageCredited(
        _ source: URL,
        with credit: CommonsPhotoCredit,
        named name: String,
        in directory: URL
    ) throws -> URL {
        assertOffMainThread("Crediting a photo must stay off the main thread")
        guard let credited = PhotoMetadataStamp.credited(try Data(contentsOf: source), with: credit) else {
            throw CreditNotWritten()
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appending(path: name, directoryHint: .notDirectory)
        try credited.write(to: destination, options: .atomic)
        return destination
    }
}
