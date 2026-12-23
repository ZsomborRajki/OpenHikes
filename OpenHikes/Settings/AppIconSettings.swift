//
//  AppIconSettings.swift
//  OpenHikes
//
//  *App Icon* in Settings: the row that says which icon the app wears, and the
//  page that changes it. Everybody can open the page and see what there is. A
//  Pro icon opens OpenHikes Pro's screen for a hiker who has not subscribed.
//

import SwiftUI

struct AppIconSettingsRow: View {
    let icons: AppIconController
    let subscription: ProSubscriptionStore
    /// Opens ``ProSupportView``, which ``SettingsView`` presents.
    let showSupport: () -> Void

    var body: some View {
        if icons.isSupported {
            NavigationLink {
                AppIconSettings(icons: icons, subscription: subscription, showSupport: showSupport)
            } label: {
                LabeledContent {
                    Text(icons.choice.title)
                } label: {
                    Label(AppIconSettings.title, systemImage: "app")
                }
            }
            .accessibilityIdentifier("settings-app-icon")
        }
    }
}

struct AppIconSettings: View {
    let icons: AppIconController
    let subscription: ProSubscriptionStore
    let showSupport: () -> Void

    @State private var showFailure = false

    private static let iconSize: CGFloat = 60

    static var title: String { String(localized: "App Icon") }

    var body: some View {
        Form {
            Section {
                row(.standard)
            }
            Section {
                ForEach(AppIconChoice.proIcons) { row($0) }
            } header: {
                Text("OpenHikes Pro")
            } footer: {
                Text("OpenHikes Pro unlocks these icons. If your subscription ends, the standard icon comes back.")
            }
        }
        .navigationTitle(Self.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .alert("Couldn’t Change Icon", isPresented: $showFailure) {
            Button("OK", role: .cancel) { /* dismiss */ }
        } message: {
            Text("Try again in a moment.")
        }
    }

    private func row(_ icon: AppIconChoice) -> some View {
        let isWorn = icons.choice == icon
        let isLocked = icon.needsPro && !subscription.isSubscribed
        return Button {
            Task { await choose(icon) }
        } label: {
            HStack(spacing: 14) {
                AppIconImage(icon: icon)
                    .frame(width: Self.iconSize)
                Text(icon.title)
                    .foregroundStyle(.primary)
                Spacer()
                if isWorn {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                } else if isLocked {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isWorn ? .isSelected : [])
        .accessibilityHint(isLocked ? Text("Opens the OpenHikes Pro screen.") : Text(verbatim: ""))
        .accessibilityIdentifier("app-icon-\(icon.rawValue)")
    }

    private func choose(_ icon: AppIconChoice) async {
        switch await icons.choose(icon) {
        case .changed, .unchanged: break
        case .needsPro: showSupport()
        case .failed: showFailure = true
        }
    }
}

#Preview {
    let subscription = ProSubscriptionStore(currentEntitlements: { true })
    return NavigationStack {
        AppIconSettings(
            icons: AppIconController(subscription: subscription),
            subscription: subscription,
            showSupport: { /* a preview has no sheet to open */ }
        )
    }
}
