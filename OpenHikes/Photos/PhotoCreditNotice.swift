//
//  PhotoCreditNotice.swift
//  OpenHikes
//
//  The credit a Wikimedia Commons copy is owed, in words, for whatever leaves
//  the app: a shared file has nothing beside it to draw the credit on, and the
//  license asks for it there too. One wording for the share sheet's message,
//  the file's own metadata and an archive's credits file.
//

import Algorithms
import Foundation
import OpenHikesData

nonisolated extension CommonsPhotoCredit {
    /// The credit a saved copy carries, or `nil` for a photograph that is not
    /// one — anything but a licensed copy goes out exactly as it was.
    ///
    /// The author is ``HikePhoto/importedAuthorName``, as it is for any
    /// photograph somebody else took; see ``HikePhotoLicense`` for why the
    /// licence does not hold it too.
    init?(_ photo: HikePhoto) {
        guard let license = photo.license else { return nil }
        self.init(author: photo.importedAuthorName, license: license)
    }

    /// The credit in words, as a card draws it.
    var line: String { PhotoLicenseCredit.line(author: author, license: license) }

    /// The credit, then the photograph's page on Commons, then the licence's
    /// own text when Commons links one — each on its own line.
    var notice: String {
        [line, license.sourceURL.absoluteString, license.url?.absoluteString]
            .compacted()
            .joined(separator: "\n")
    }
}
