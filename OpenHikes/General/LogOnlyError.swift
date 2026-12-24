//
//  LogOnlyError.swift
//  OpenHikes
//

import CloudKit
import Foundation

/// An error no hiker reads: callers branch on its case or log it, so it has
/// no sentence to translate.
///
/// `publicLogText` prints its associated values in the public
/// log, so none may hold where the hiker is.
nonisolated protocol LogOnlyError: Error {}

nonisolated extension Error {
    /// What a public log line says of this error: the case and its values for
    /// a ``LogOnlyError``, the codes of a file's or CloudKit's, and the
    /// system's sentence for any other. A `URLError`'s names a host at most.
    ///
    /// Never `String(describing:)` of any but the first. A `URLError` prints
    /// the address it failed on, and a map square's or a Commons search's says
    /// where the hiker looked. Nor a file's or CloudKit's sentence: it names
    /// the file, which for a saved tile is its square, or the record.
    var publicLogText: String {
        if self is any LogOnlyError { return String(describing: self) }
        let system = self as NSError
        guard [NSCocoaErrorDomain, CKErrorDomain].contains(system.domain) else { return localizedDescription }
        return ([system] + system.underlyingErrors.map { $0 as NSError })
            .map { "\($0.domain) \($0.code)" }
            .joined(separator: ", ")
    }
}
