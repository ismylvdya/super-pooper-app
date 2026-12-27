import SwiftUI

struct NotificationSettingsSection: View {
    @Environment(AppModel.self) private var model

    /// The offered lengths, with the one set by hand in the settings file among them.
    private func snoozeChoices(including minutes: Int) -> [Int] {
        Array(Set(model.config.rules.notifications.snoozeChoices + [minutes])).sorted()
    }

    private var repeatChoices: [Int] {
        let choices = model.config.rules.notifications.overdueRepeatChoices
        return Array(Set(choices + [repeatMinutes])).sorted()
    }

    private var repeatMinutes: Int {
        let minutes = model.settings.notifications.overdueRepeatMinutes
        return minutes > 0 ? minutes : model.config.defaultSettings.values.notifications.overdueRepeatMinutes
    }

    var body: some View {
        PlateSection(header: "settings.notifications", hint: "settings.notifications.hint") {
            PlateRow(icon: .notifications, title: "settings.notifications.enabled", info: "info.settings.notifications") {
                SwitchToggle("settings.notifications.enabled", isOn: Binding(
                    get: { model.settings.notifications.enabled },
                    set: { value in model.updateSettings { $0.notifications.enabled = value } }
                ))
                .labelsHidden()
                .disabled(!model.config.flags.notifications)
            }
            PlateRow(icon: .snooze, title: "settings.notifications.snooze", info: "info.settings.notifications.snooze") {
                Picker("settings.notifications.snooze", selection: Binding(
                    get: { model.settings.notifications.snoozeMinutes },
                    set: { value in model.updateSettings { $0.notifications.snoozeMinutes = value } }
                )) {
                    ForEach(snoozeChoices(including: model.settings.notifications.snoozeMinutes), id: \.self) { Text(L10n.format("common.minutes", $0)).tag($0) }
                }
                .labelsHidden()
                .accessibilityIdentifier("settings.notifications.snooze")
            }
            PlateRow(icon: nil, title: "settings.notifications.repeatsOverdue", info: "info.settings.notifications.repeatsOverdue") {
                SwitchToggle("settings.notifications.repeatsOverdue", isOn: Binding(
                    get: { model.settings.notifications.repeatsOverdue },
                    set: { value in model.updateSettings { $0.notifications.repeatsOverdue = value } }))
                    .labelsHidden()
                    .accessibilityIdentifier("settings.notifications.repeatsOverdue")
            }
            PlateRow(icon: nil, title: "settings.notifications.overdueRepeatMinutes") {
                Picker("settings.notifications.overdueRepeatMinutes", selection: Binding(
                    get: { repeatMinutes },
                    set: { value in model.updateSettings { $0.notifications.overdueRepeatMinutes = value } }
                )) {
                    ForEach(repeatChoices, id: \.self) { Text(L10n.format("common.minutes", $0)).tag($0) }
                }
                .labelsHidden()
                .disabled(!model.settings.notifications.repeatsOverdue)
                .accessibilityIdentifier("settings.notifications.overdueRepeatMinutes")
            }
            PlateRow(icon: .alarm, title: "settings.notifications.alarmSound", info: "info.alarm") {
                AlarmSoundMenu(selected: model.settings.notifications.alarmSound, defaultChoice: model.config.defaultSettings.values.notifications.alarmSound,
                               shown: model.alarmSoundTitle(model.settings.notifications.alarmSound)) { value in
                    if let value { model.updateSettings { $0.notifications.alarmSound = value } }
                }
                .accessibilityIdentifier("settings.notifications.alarmSound")
            }
            CustomAlarmSoundRows()
            PlateRow(icon: .snooze, title: "settings.alarm.snoozeMinutes") {
                Picker("settings.alarm.snoozeMinutes", selection: Binding(
                    get: { model.settings.notifications.alarmSnoozeMinutes },
                    set: { value in model.updateSettings { $0.notifications.alarmSnoozeMinutes = value } }
                )) {
                    ForEach(snoozeChoices(including: model.settings.notifications.alarmSnoozeMinutes), id: \.self) {
                        Text(L10n.format("common.minutes", $0)).tag($0)
                    }
                }
                .labelsHidden()
                .accessibilityIdentifier("settings.alarm.snoozeMinutes")
            }
            PlateRow(icon: nil, title: "settings.alarm.snoozeText", info: "info.settings.alarm.look") {
                TextField(L10n.snoozeTitle(minutes: model.settings.notifications.alarmSnoozeMinutes), text: Binding(get: { model.settings.notifications.alarmSnoozeText },
                                                        set: { value in model.updateSettings { $0.notifications.alarmSnoozeText = value } }))
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("settings.alarm.snoozeText")
            }
            PlateRow(icon: nil, title: "settings.alarm.snoozeIcon") { SnoozeIconMenu() }
            PlateRow(icon: nil, title: "settings.alarm.snoozeFill") { ColorField(token: .alarmButton) }
            PlateRow(icon: nil, title: "settings.alarm.snoozeWords") { ColorField(token: .alarmButtonText) }
            PlateRow(icon: .signing, title: "settings.notifications.signing", info: "info.settings.notifications.signing") {}
            TextField("notification.signing.placeholder", text: Binding(
                get: { model.settings.notifications.signingMessage },
                set: { value in model.updateSettings { $0.notifications.signingMessage = value } }
            ), axis: .vertical)
            .accessibilityIdentifier("settings.notifications.signingMessage")
        }
    }
}
