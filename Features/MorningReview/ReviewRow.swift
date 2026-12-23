import ListEngineChumbulev
import MenuEngineChumbulev
import SwiftUI

/// One row of the review, as the list engine draws it: the name (grey once done), the chips that only show something
/// (a habit, a problem, a description) right of it, the parent's name over it, the started icon before it, and under it the
/// chips that change the task: High, the due date, energy, pleasant, the status (`ListActionChip`).
@MainActor
struct ReviewRow {
    let model: AppModel
    let tokens: DesignTokens
    let icons: IconSet
    let chipOrder: [RowChipKind]
    let displayScale: CGFloat
    /// Opens the exact date and time picker for the task of that name.
    let pickDue: (String) -> Void

    func content(_ item: DayItem) -> ListRowContent {
        let task = item.task
        let started = task.isStarted && !item.isDone
        return ListRowContent(title: task.name, chips: indicators(item),
                              icon: started ? .app(icons[.started]) : nil, iconColor: started ? ThemeColor(tokens.uiColor(.systemBlue)) : nil, iconGap: ListTheme.taskIconGap(started: started),
                              titleColor: item.isDone ? ThemeColor(tokens.uiColor(.secondaryText)) : nil,
                              actionChips: chips(item), overline: item.project)
    }

    /// The chips that only show something, in the pool's order (`RowChipKind.isIndicator`).
    private func indicators(_ item: DayItem) -> [ListChip] {
        RowChip.listChips(for: item, order: chipOrder.filter(\.isIndicator), context: model.context(), icons: icons, tokens: tokens)
    }

    private func chips(_ item: DayItem) -> [ListActionChip] {
        let task = item.task
        var chips = [
            toggle(.high, isOn: task.isHighPriority, task: task) { [.highPriority(!$0.isHighPriority)] },
            due(task),
            // One feel: turning one on turns the other off.
            toggle(.needEnergy, isOn: task.feel == .needEnergy, task: task) { [.feel($0.feel == .needEnergy ? .neutral : .needEnergy)] },
            toggle(.pleasant, isOn: task.feel == .pleasant, task: task) { [.feel($0.feel == .pleasant ? .neutral : .pleasant)] },
        ]
        if !task.isHabit { chips.append(status(task)) }
        return chips
    }

    /// The new value is decided from the note as it is when the edit runs (two quick taps go there and back).
    private func toggle(_ look: ChipLook, isOn: Bool, task: TaskItem, changes: @escaping (TaskItem) -> [TaskEdit]) -> ListActionChip {
        ListActionChip(id: "\(look)", icon: .app(icons[look.icon]), color: ThemeColor(tokens.uiColor(look.tint ?? .secondaryText)),
                       activeTintOpacity: look == .high ? tokens.opacity(.toggleChipFill) : nil,
                       isOn: isOn, action: .tap {
            Haptics.play(.select)
            Task { await model.edit(task.name, changes) }
        })
    }

    /// Today / Tomorrow / an exact date and time; the chosen one is checked, choosing it again removes the date. Today and
    /// Tomorrow are logical days, as the task page's chips.
    private func due(_ task: TaskItem) -> ListActionChip {
        let context = model.context()
        let selected = QuickDue.selection(of: task.ownDue, context: context)
        var choices = QuickDue.allCases.map { chip in
            MenuAction(title: chip.title(in: context), selection: { selected == chip }, run: {
                Task {
                    if selected == chip {
                        await model.edit(task.name) { $0.clearingOwnDue() }
                    } else {
                        await model.setLocalDue(QuickDue.toggling(chip, due: task.ownDue, context: context), of: task.name)
                    }
                }
            })
        }
        choices.append(MenuAction(title: L10n.string("review.due.exact"), selection: { task.ownDue != nil && selected == nil }, run: {
            pickDue(task.name)
        }))
        let look = RowChip.dateLook(for: task, context: context)
        let tint = tokens.uiColor(look == .pastDate ? .pastDateIcon : .systemBlue)
        return ListActionChip(id: "due", icon: .app(icons[.due]), color: ThemeColor(tint),
                              activeFill: ThemeColor(tint.withAlphaComponent(tokens.opacity(.toggleChipFill))),
                              isOn: task.ownDue != nil, accessibilityLabel: L10n.string("taskPage.due.date"),
                              accessibilityValue: task.ownDue.map { DueText.format($0, context: context) },
                              onHold: { clearDate(of: task.name) },
                              holdLabel: task.ownDue == nil ? nil : L10n.string("taskPage.due.clear"),
                              action: .actionMenu(choices, selectionMode: .single))
    }

    private func clearDate(of name: String) {
        guard model.task(named: name)?.ownDue != nil else { return }
        Haptics.play(.alarmSet)
        Task { await model.edit(name) { $0.clearingOwnDue() } }
    }

    private func status(_ task: TaskItem) -> ListActionChip {
        let choices = StatusMenuChoices(model: model, tokens: tokens, icons: icons, scale: displayScale)
            .actions(current: task.status) { status in
                Task { _ = await model.setStatus(status, of: task.name) }
            }
        return ListActionChip(id: "status", icon: .app(icons[.status]), accessibilityLabel: L10n.string("taskPage.status"),
                              accessibilityValue: StatusText.title(task.status),
                              action: .actionMenu(choices, selectionMode: .single))
    }
}
