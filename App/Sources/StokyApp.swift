import StokyAPI
import StokyCore
import SwiftUI

@main
struct StokyApp: App {
    @State private var accounts = Accounts(
        secrets: Keychain(),
        defaults: .standard,
        userAgent: ServerConfiguration.userAgent(
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
            model: UIDevice.current.model,
            osVersion: UIDevice.current.systemVersion))

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(accounts)
                .tint(Color.stokyPrimary)
        }
    }
}

/// `THEME_MODES` in `stoky/src/lib/theme.ts`. A property of the screen being
/// looked at, so it is the device's and not the account's:
/// `@AppStorage(ThemeMode.key) private var theme = ThemeMode.system`.
nonisolated enum ThemeMode: String, CaseIterable {
    case system, light, dark

    static let key = "theme"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
