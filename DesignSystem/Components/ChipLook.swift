import SwiftUI

/// What a task's property looks like wherever it is drawn as a chip or an icon: its symbol and its color. One table
/// for the chips of the rows, their order in the settings and the morning review.
enum ChipLook: CaseIterable {
    case problem, high, needEnergy, pleasant, habit, overdue, date, description

    var icon: Icon {
        switch self {
        case .problem: .problem
        case .high: .high
        case .needEnergy: .energy
        case .pleasant: .pleasant
        case .habit: .habit
        case .overdue: .overdue
        case .date: .due
        case .description: .description
        }
    }

    /// Its own color; nil = the grey of a plain chip.
    var tint: ColorToken? {
        switch self {
        case .problem: .problem
        case .high: .high
        case .needEnergy: .energy
        case .pleasant: .heart
        case .habit: .habit
        case .overdue: .overdue
        case .date: .dateIcon
        case .description: .descriptionIcon
        }
    }
}

extension DesignTokens {
    /// The color a property's chip or icon is drawn in.
    func color(of look: ChipLook) -> Color {
        color(look.tint ?? .secondaryText)
    }
}
