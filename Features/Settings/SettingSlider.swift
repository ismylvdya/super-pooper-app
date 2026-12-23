import SwiftUI

/// A percentage with a slider that snaps to the step in `rules.json`.
struct SettingSlider: View {
    @Environment(AppModel.self) private var model
    let icon: Icon?
    let title: LocalizedStringKey
    var info: LocalizedStringKey?
    let value: WritableKeyPath<AppSettings, Double>
    let limits: RulesConfig.Limits.Range
    let accessibilityID: String

    var body: some View {
        let current = model.settings[keyPath: value]
        PlateRow(icon: icon, title: title, info: info) { PercentText(value: current) }
        slider(Binding(get: { current }, set: { new in model.updateSettings { $0[keyPath: value] = limits.snapped(new) } }))
            .accessibilityIdentifier(accessibilityID)
    }

    @ViewBuilder private func slider(_ binding: Binding<Double>) -> some View {
        if let step = limits.step, step > 0 {
            Slider(value: binding, in: limits.closed, step: step)
        } else {
            Slider(value: binding, in: limits.closed)
        }
    }
}

/// A percentage shown with up to two decimal places, in the secondary color.
struct PercentText: View {
    @Environment(\.tokens) private var tokens
    let value: Double

    var body: some View {
        Text(value.formatted(.percent.precision(.fractionLength(0...2)))).monospacedDigit().foregroundStyle(tokens.color(.secondaryText))
    }
}
