//
//  FileSizeText.swift
//  OpenHikes
//

import Foundation

nonisolated extension Int64 {
    /// This many bytes as the app writes a file's size: "52.4 MB".
    var fileSizeText: String { formatted(.byteCount(style: .file)) }
}
