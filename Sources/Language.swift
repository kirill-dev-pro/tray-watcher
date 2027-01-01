import Foundation

/// English, or Russian where the Mac is in Russian; the panel's menu can fix either.
enum Language: String, CaseIterable {
    case system, en, ru

    static var choice: Language {
        get { UserDefaults.standard.string(forKey: "language").flatMap(Language.init) ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "language"); russian = isRussian }
    }
    private static var isRussian: Bool {
        if let i = CommandLine.arguments.firstIndex(of: "--language"), CommandLine.arguments.count > i + 1 { return CommandLine.arguments[i + 1] == "ru" }
        return choice == .system ? Locale.preferredLanguages.first?.hasPrefix("ru") == true : choice == .ru
    }
    static private(set) var russian = isRussian

    var title: String {
        switch self {
        case .system: return tr("As in macOS", "Как в macOS")
        case .en: return "English"
        case .ru: return "Русский"
        }
    }
}

func tr(_ en: String, _ ru: String) -> String { Language.russian ? ru : en }

private func number(_ v: Double) -> String { String(format: "%.1f", locale: Locale(identifier: Language.russian ? "ru" : "en"), v) }
func whole(_ v: Double) -> String { "\(Int(v.rounded()))" + tr("%", "\u{00a0}%") }
func percent(_ v: Double) -> String { v < 9.95 ? number(v) + tr("%", "\u{00a0}%") : whole(v) }
func bytes(_ v: Double) -> String { (v >= GB ? number(v / GB) + "\u{00a0}" + tr("GB", "ГБ") : "\(Int(v / 1_048_576))\u{00a0}" + tr("MB", "МБ")) }
