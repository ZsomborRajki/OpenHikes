//
//  ImageDataFormat.swift
//  OpenHikesData
//
//  The extension a photograph's bytes are stored under. Here beside
//  ``HikePhoto``, whose file names are built from it; the store that writes
//  the bytes is `HikePhotoStore`, in the app.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The extension an image's bytes are stored under, read from the bytes and
/// not from a picker, which reports the *asset's* types: HEIC bytes in a file
/// named `.jpg` only go wrong in somebody else's photo library.
nonisolated public struct ImageDataFormat: Equatable, Sendable {
    /// What the camera's photographs are stored as. `jpeg` and not `jpg`, because
    /// that is what ``detect(in:)`` answers for JPEG bytes.
    public static let jpeg = Self(pathExtension: "jpeg")

    public let pathExtension: String

    /// `nil` when the data is not a decodable image at all, which is the one
    /// answer an import has to be able to give.
    public static func detect(in data: Data) -> Self? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier),
              type.conforms(to: .image),
              let detected = type.preferredFilenameExtension
        else { return nil }
        return Self(pathExtension: detected)
    }

    public init(pathExtension: String) {
        self.pathExtension = pathExtension
    }
}
