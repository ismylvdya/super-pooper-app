import SwiftUI

/// The kinds of property chips at the right of a task row; the user sets their order (Settings → Pool).
enum RowChipKind: String, CaseIterable, Hashable, Sendable {
    case problem, feel, habit, date, description

    /// The saved order (raw names); kinds it lacks follow in the built-in order, unknown names are skipped.
    static func ordered(_ names: [String]) -> [RowChipKind] {
        let saved = names.compactMap(RowChipKind.init(rawValue:))
        return saved + allCases.filter { !saved.contains($0) }
    }

    /// The looks a chip of this kind can have (a feel chip: the energy one or the heart).
    var looks: [ChipLook] {
        switch self {
        case .problem: [.problem]
        case .feel: [.needEnergy, .pleasant]
        case .habit: [.habit]
        case .date: [.date]
        case .description: [.description]
        }
    }

    /// The icon of its first look: the widest a layout has to leave room for (the page peek).
    var icon: Icon { looks[0].icon }

    /// Only shows something about the task, cannot be changed from a chip (a habit or a repeatable task, a
    /// problem); the feel is set by a chip of its own. The morning review shows these right of the name (D-185).
    var isIndicator: Bool { self != .feel && self != .date }
}

/// The property chips shown at the right of a task title.
struct RowChip: Identifiable {
    let kind: RowChipKind
    let look: ChipLook

    var id: String { kind.rawValue }

    static func chips(for item: DayItem, order: [RowChipKind], context: DayContext? = nil) -> [RowChip] {
        order.compactMap { kind in look(of: kind, for: item, context: context).map { RowChip(kind: kind, look: $0) } }
    }

    static func dateLook(for task: TaskItem, context: DayContext?) -> ChipLook? {
        guard let due = task.ownDue else { return nil }
        let isPast = context.map { $0.logicalDay(of: due) < $0.today } ?? task.isOverdue
        return isPast ? .pastDate : .date
    }

    private static func look(of kind: RowChipKind, for item: DayItem, context: DayContext?) -> ChipLook? {
        let task = item.task
        switch kind {
        case .problem: return item.problems.isEmpty ? nil : .problem
        case .habit: return task.isHabit ? .habit : nil
        case .date: return dateLook(for: task, context: context)
        case .description: return task.hasDescription == true ? .description : nil
        case .feel:
            switch task.feel {
            case .needEnergy: return .needEnergy
            case .pleasant: return .pleasant
            case .neutral: return nil
            }
        }
    }
}

extension EnvironmentValues {
    @Entry var rowDateContext: DayContext? = nil
    @Entry var taskRowIndicators: ([RowChip], IconSet, DesignTokens) -> AnyView = { _, _, _ in AnyView(EmptyView()) }
}

private struct ChipOrderKey: EnvironmentKey {
    static let defaultValue = RowChipKind.allCases
}

extension EnvironmentValues {
    /// The order of the chips in task rows (from the settings).
    var chipOrder: [RowChipKind] {
        get { self[ChipOrderKey.self] }
        set { self[ChipOrderKey.self] = newValue }
    }
}
