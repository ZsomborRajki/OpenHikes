//
//  LogOnlyError.swift
//  OpenHikes
//

import Foundation

/// An error no hiker reads: callers branch on its case or log it, so it has
/// no sentence to translate.
///
/// `publicLogText` prints its associated values in the public
/// log, so none may hold where the hiker is.
nonisolated protocol LogOnlyError: Error {}

nonisolated extension Error {
    /// What a public log line says of this error: the case and its values for
    /// a ``LogOnlyError``, and the system's sentence for any other.
    ///
    /// Never `String(describing:)` of any other. A `URLError` prints the
    /// address it failed on, and a Commons search's holds a coordinate.
    var publicLogText: String {
        self is any LogOnlyError ? String(describing: self) : localizedDescription
    }
}
