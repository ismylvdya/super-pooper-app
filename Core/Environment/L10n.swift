import Foundation

/// String Catalog lookups for text built outside SwiftUI views (banners, notifications).
enum L10n {
    static func string(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), arguments: arguments)
    }

    static func snoozeTitle(minutes: Int) -> String {
        format("action.snooze.duration", minutes)
    }
}
