import MenuEngineChumbulev
import SwiftUI

/// The one menu an alarm's sound is chosen in, for a task, a habit and the settings' default: Off where it may be turned off
/// here, the default, Vibrate only and, past a divider, Choose with every other sound. Each pick plays the sound and leaves the
/// menu open; tapping the sound that is playing stops it and changes nothing.
struct AlarmSoundMenu<MenuLabel: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.rules) private var rules
    @State private var previewTask: Task<Void, Never>?
    /// What rings: nil = the default.
    let selected: String?
    /// False while the alarm is off: nothing is chosen in the menu then.
    var isOn = true
    /// What the Default item stands for and chooses: the settings' sound for an item (nil, it follows them); the sound
    /// the app ships with in the settings themselves.
    var defaultChoice: String?
    /// Off comes first when given (habits and repeatable tasks).
    var onOff: (() -> Void)?
    let onChoose: (String?) -> Void
    @ViewBuilder let label: () -> MenuLabel

    var body: some View {
        MenuBubbleButton(selectionMode: .single, onDismiss: stopPreview, actions: soundActions, label: label)
            .onDisappear(perform: stopPreview)
    }

    private func soundActions() -> [MenuAction] {
        var current = selected
        var enabled = isOn
        func item(_ id: String?, title: String) -> MenuAction {
            MenuAction(title: title, selection: { enabled && current == id }, dismissesMenu: false, run: {
                let repeated = enabled && current == id
                current = id
                enabled = true
                pick(id, repeatsSelection: repeated)
            })
        }
        var actions: [MenuAction] = []
        if let onOff { actions.append(MenuAction(title: L10n.string("alarm.off"), run: onOff)) }
        actions.append(item(defaultChoice, title: L10n.format("alarm.sound.defaultNamed", model.alarmSoundTitle(defaultSound))))
        actions.append(item(rules.alarms.vibrateSound, title: model.alarmSoundTitle(rules.alarms.vibrateSound)))
        actions.append(MenuAction(title: L10n.string("alarm.sound.choose"), dividerBefore: true, child: {
            .init(actions: model.alarmSounds.filter { $0.id != rules.alarms.vibrateSound }.map {
                item($0.id, title: L10n.string($0.title))
            }, selectionMode: .single)
        }))
        return actions
    }

    private var defaultSound: String { defaultChoice ?? model.settings.notifications.alarmSound }

    private func pick(_ id: String?, repeatsSelection: Bool) {
        let sound = id ?? defaultSound
        let file = model.alarmSounds.first { $0.id == sound }?.file
        if repeatsSelection, AlarmSoundPreview.isPlaying(file) { return stopPreview() }
        stopPreview()
        onChoose(id)
        previewTask = Task {
            await model.prepareAlarmSound(sound)
            guard !Task.isCancelled else { return }
            if sound == rules.alarms.vibrateSound { AlarmSoundPreview.vibrate() } else { AlarmSoundPreview.play(file) }
        }
    }

    private func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        AlarmSoundPreview.stop()
    }
}

extension AlarmSoundMenu where MenuLabel == AlarmSoundValue {
    /// As a row's value: the sound's name and the chevrons a picker has.
    init(selected: String?, defaultChoice: String? = nil, onOff: (() -> Void)? = nil, shown: String, onChoose: @escaping (String?) -> Void) {
        self.init(selected: selected, defaultChoice: defaultChoice, onOff: onOff, onChoose: onChoose) { AlarmSoundValue(shown: shown) }
    }
}

/// The chosen sound's name in a row.
struct AlarmSoundValue: View {
    @Environment(\.icons) private var icons
    @Environment(\.tokens) private var tokens
    let shown: String

    var body: some View {
        HStack(spacing: tokens.space(.valueChevronGap)) {
            Text(verbatim: shown).lineLimit(1)
            Image(systemName: icons[.menuChevrons]).imageScale(.small)
        }
        // The room a system picker leaves at its end: the values of a plate stand on one line.
        .padding(.trailing, tokens.space(.menuValueInset))
        .padding(.vertical, tokens.space(.menuValueVertical))
    }
}
