//
//  AlertTextSelection.swift
//  OpenHikes
//
//  Selects everything in an alert's text field as the alert comes up, so the
//  first key typed replaces what the field opened holding.
//
//  An alert ignores its field's `selection:` binding, measured on iOS 27.2: it
//  builds a `UITextField` of its own, and the selection is not among what it
//  copies. So the field is asked itself, when it says in a notification that
//  it has begun editing, which it does as its alert comes up.
//
//  Every text field in the app posts that notification, so the caller says
//  when its alert is up. And a field can begin editing again under one alert,
//  as when the app comes back to the front, so only one still holding what it
//  opened with is selected: a name half typed is never selected to be typed
//  over.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension View {
    /// Selects all of `text` in a field that begins editing holding it while
    /// `isPresented` is true: the alert this is attached beside, whose field
    /// opens with `text` in it.
    func selectsAlertText(_ text: String?, while isPresented: Bool) -> some View {
        modifier(AlertTextSelection(text: text, isPresented: isPresented))
    }
}

struct AlertTextSelection: ViewModifier {
    let text: String?
    let isPresented: Bool

    /// Whether a field that has begun editing holding `fieldText` is the
    /// alert's, as it opened: the alert is up, it opened with some text, and
    /// the field still holds that and nothing else.
    static func selects(_ fieldText: String?, opening text: String?, isPresented: Bool) -> Bool {
        isPresented && text != nil && fieldText == text
    }

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        content.onReceive(
            NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)
        ) { notification in
            guard let field = notification.object as? UITextField,
                  Self.selects(field.text, opening: text, isPresented: isPresented) else { return }
            field.selectAll(nil)
        }
        #else
        content
        #endif
    }
}
