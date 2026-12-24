import SwiftUI

/// Weeks in a habit's history, oldest first. The app can make each day's circle interactive.
struct HabitGridView: View {
    @Environment(\.tokens) private var tokens
    @Environment(\.self) private var environment
    let grid: HabitGrid
    let color: Color
    let metrics: HabitDotMetrics
    var fadesTop = false
    var dayInteraction: ((LocalDate, AnyView, CGFloat, CGFloat, @escaping () -> UIImage?) -> AnyView)?

    var body: some View {
        VStack(spacing: metrics.spacing) {
            // A week is known by its first day: weeks added on top are new rows, the others keep theirs.
            ForEach(Array(grid.weeks.enumerated()), id: \.element.first?.date) { index, week in
                HStack(spacing: metrics.spacing) {
                    ForEach(week, id: \.date) { day in
                        cell(day)
                    }
                }
                .opacity(fadesTop && index == 0 && grid.weeks.count > 1 ? tokens.opacity(.gridFadedWeek) : 1)
            }
        }
    }

    @ViewBuilder private func cell(_ day: HabitGrid.Day) -> some View {
        let view = HabitDayCell(cell: day.cell, color: color, metrics: metrics)
        if let dayInteraction, let outline = metrics.outline(of: day.cell) {
            let inset = (metrics.cell - outline) / 2
            let anchor = view
                .contentShape(Circle().inset(by: inset))
                .accessibilityLabel(Text(verbatim: day.date.isoString))
                .accessibilityAddTraits(.isButton)
            dayInteraction(day.date, AnyView(anchor), inset, liftScaleFactor(for: day.cell)) {
                let renderer = ImageRenderer(content: view.frame(width: outline, height: outline)
                    .environment(\.self, environment))
                renderer.scale = environment.displayScale
                return renderer.uiImage
            }
        } else {
            view
        }
    }

    private func liftScaleFactor(for cell: HabitCell) -> CGFloat {
        switch cell {
        case .open, .missed, .notScheduled: 1 - metrics.ringRatio / 2
        default: 1
        }
    }
}
