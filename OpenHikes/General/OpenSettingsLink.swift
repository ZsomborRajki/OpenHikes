//
//  OpenSettingsLink.swift
//  OpenHikes
//
//  The way back into Settings after a permission was turned off.
//

import SwiftUI
#if os(iOS)
import UIKit
#endif

enum OpenSettingsLink {
    /// *Open Settings*, or nothing at all where there is no Settings app to
    /// open.
    ///
    /// A `Link` rather than a `Button`: an alert button that runs
    /// `UIApplication.open` dismisses first and leaves without a trace if the
    /// URL fails. A `@ViewBuilder` property rather than a `View`, because an
    /// alert builds its buttons from the views it is handed.
    @ViewBuilder static var link: some View {
        #if os(iOS)
        if let settings = URL(string: UIApplication.openSettingsURLString) {
            Link("Open Settings", destination: settings)
        }
        #endif
    }
}
