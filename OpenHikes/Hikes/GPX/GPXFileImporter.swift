//
//  GPXFileImporter.swift
//  OpenHikes
//
//  The document picker the sheet's *Import GPX* opens.
//

import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// - Parameter onFailed: the picker could not hand over a file at all, which
    ///   the hiker has to be told as for an unreadable one.
    func gpxFileImporter(
        isPresented: Binding<Bool>,
        onImport: @escaping ([URL]) -> Void,
        onFailed: @escaping () -> Void
    ) -> some View {
        fileImporter(
            isPresented: isPresented,
            allowedContentTypes: GPXContentTypes.importable,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case let .success(urls): onImport(urls)
            case .failure: onFailed()
            }
        }
    }
}

nonisolated enum GPXContentTypes {
    /// XML stays as a fallback for a track exported under a different extension.
    static var importable: [UTType] { [.gpx, .xml] }
}
