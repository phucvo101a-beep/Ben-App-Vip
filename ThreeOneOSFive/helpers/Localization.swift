import Combine
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case vietnamese = "vi"
    case korean = "ko"

    var id: String { rawValue }
    var locale: Locale { Locale(identifier: rawValue) }

    var badgeCode: String {
        switch self {
        case .english: return "EN"
        case .vietnamese: return "VI"
        case .korean: return "KO"
        }
    }

    var displayName: String {
        switch self {
        case .english: return "English"
        case .vietnamese: return "Tiếng Việt"
        case .korean: return "한국어"
        }
    }

    var nativeSubtitle: String {
        switch self {
        case .english: return "English interface"
        case .vietnamese: return "Giao diện Tiếng Việt"
        case .korean: return "Korean (한국어)"
        }
    }

    func text(_ key: String) -> String {
        localizedBundle.localizedString(forKey: key, value: key, table: nil)
    }

    func text(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }

    private var localizedBundle: Bundle {
        guard let path = Bundle.main.path(forResource: rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            return .main
        }
        return bundle
    }
}

@MainActor
final class LanguageSettingsStore: ObservableObject {
    private static let languageStorageKey = "app.selectedLanguage"

    @Published var language: AppLanguage

    init(userDefaults: UserDefaults = .standard) {
        if let raw = userDefaults.string(forKey: Self.languageStorageKey),
           let stored = AppLanguage(rawValue: raw) {
            self.language = stored
        } else {
            self.language = .vietnamese
        }
    }

    func select(_ newLanguage: AppLanguage) {
        language = newLanguage
        UserDefaults.standard.set(newLanguage.rawValue, forKey: Self.languageStorageKey)
    }
}

private struct AppLanguageEnvironmentKey: EnvironmentKey {
    static let defaultValue = AppLanguage.vietnamese
}

extension EnvironmentValues {
    var appLanguage: AppLanguage {
        get { self[AppLanguageEnvironmentKey.self] }
        set { self[AppLanguageEnvironmentKey.self] = newValue }
    }
}

extension ExploitStatus {
    func displayText(language: AppLanguage) -> String {
        switch self {
        case .notStarted:
            return language.text("status.not_attempted")
        case .success(let method):
            let localizedMethod = method == "Simulator preview"
                ? language.text("method.simulator_preview")
                : method
            return language.text("status.ok_via", localizedMethod)
        case .failed(let method, let code):
            return language.text("status.failed_via", method, code)
        case .unsupported(let message):
            return language.text("status.unsupported_reason", message)
        }
    }
}
