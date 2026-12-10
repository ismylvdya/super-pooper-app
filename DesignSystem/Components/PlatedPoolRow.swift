import SwiftUI

/// A pool row on its plate with its high-priority tint.
struct PlatedPoolRow<Row: View>: View {
    @Environment(\.tokens) private var tokens
    let item: DayItem
    let plate: PoolRowPlate
    @ViewBuilder let row: Row

    var body: some View {
        row.poolRowPlate(plate, isDone: item.isFinished, tint: tokens.plateTint(for: item.task))
    }
}
