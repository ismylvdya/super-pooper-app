import SwiftUI

/// The kinds of property chips at the right of a task row; the user sets their order (Settings → Pool).
enum RowChipKind: String, CaseIterable, Hashable, Sendable {
    case problem, overdue, feel, habit, date

    /// The saved order (raw names); kinds it lacks follow in the built-in order, unknown names are skipped.
    static func ordered(_ names: [String]) -> [RowChipKind] {
        let saved = names.compactMap(RowChipKind.init(rawValue:))
        return saved + allCases.filter { !saved.contains($0) }
    }

    /// The looks a chip of this kind can have (a feel chip: the energy one or the heart).
    var looks: [ChipLook] {
        switch self {
        case .problem: [.problem]
        case .overdue: [.overdue]
        case .feel: [.needEnergy, .pleasant]
        case .habit: [.habit]
        case .date: [.date]
        }
    }

    /// The icon of its first look: the widest a layout has to leave room for (the page peek).
    var icon: Icon { looks[0].icon }

    /// Only shows something about the task, cannot be changed from a chip (a habit or a repeatable task, overdue, a
    /// problem); the feel is set by a chip of its own. The morning review shows these right of the name (D-185).
    var isIndicator: Bool { self != .feel && self != .date }
}

/// The property chips shown at the right of a task title.
struct RowChip: Identifiable {
    let kind: RowChipKind
    let look: ChipLook

    var id: String { kind.rawValue }

    static func chips(for item: DayItem, order: [RowChipKind]) -> [RowChip] {
        order.compactMap { kind in look(of: kind, for: item).map { RowChip(kind: kind, look: $0) } }
    }

    private static func look(of kind: RowChipKind, for item: DayItem) -> ChipLook? {
        let task = item.task
        switch kind {
        case .problem: return item.problems.isEmpty ? nil : .problem
        case .overdue: return task.isOverdue ? .overdue : nil
        case .habit: return task.isHabit ? .habit : nil
        case .date: return task.ownDue != nil ? .date : nil
        case .feel:
            switch task.feel {
            case .needEnergy: return .needEnergy
            case .pleasant: return .pleasant
            case .neutral: return nil
            }
        }
    }
}

/// Row chips as bare icons in a row, each in its look's color (on a high-priority fill: the colors for it).
struct RowChipIcons: View {
    @Environment(\.tokens) private var tokens
    let chips: [RowChip]
    let onFill: Bool

    var body: some View {
        HStack(spacing: tokens.space(.chipGap)) {
            ForEach(chips) { chip in
                IconGlyph(chip.look.icon, font: .chip)
                    .font(tokens.font(.chip))
                    .foregroundStyle(tokens.color(of: chip.look, onFill: onFill))
            }
        }
        .fixedSize()
    }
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
