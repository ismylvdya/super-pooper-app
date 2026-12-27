import Foundation

enum AlarmSnoozeLabel {
    static let minutesPlaceholder = "{minutes}"

    static func text(template: String, minutes: Int, defaultTitle: String) -> String {
        guard !template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return defaultTitle }
        return template.replacingOccurrences(of: minutesPlaceholder, with: minutes.formatted())
    }
}
