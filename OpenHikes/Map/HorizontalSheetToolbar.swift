//
//  HorizontalSheetToolbar.swift
//  OpenHikes
//
//  Keeps the toolbar of the map screen's sheet across the top of the sheet on
//  an iPhone Duo. A closed Duo stands a sheet's toolbar up along its trailing
//  edge, and at the compact detent that leaves room for *Back* and nothing
//  below it. Everything outside the sheet keeps the system's bars.
//
//  `toolbarVerticalBehavior(_:)` is iOS 27.1's. The gate is the SwiftUI
//  module's version, because `compiler(>=6.4)` cannot tell the 27.1 SDK (8.0.85)
//  from 27.0's (8.0.84).
//

import SwiftUI

extension View {
    @ViewBuilder
    func horizontalSheetToolbar() -> some View {
        #if canImport(SwiftUI, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            toolbarVerticalBehavior(.disabled)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
