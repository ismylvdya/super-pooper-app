import ListEngineChumbulev
import SwiftUI

/// The order of the property icons in task rows, set by dragging.
struct ChipOrderScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tokens) private var tokens

    var body: some View {
        let kinds = RowChipKind.ordered(model.settings.pool.chipOrder)
        EnginePageScaffold(title: L10n.string("chipOrder.title")) { header, onScroll in
            ReorderableList(sections: Binding(get: { .single(kinds.map { OrderedRow(id: $0.rawValue) }) },
                                              set: { sections in model.updateSettings { $0.pool.chipOrder = sections.flatMap(\.items).map(\.id) } }),
                            look: "lists", features: .orderOnly,
                            onScroll: onScroll, header: header,
                            footer: AnyView(PlateHint(text: Text("chipOrder.footer"))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, ListTheme.app.rows.sideInset))) { row in
                if let kind = RowChipKind(rawValue: row.id) {
                    HStack(spacing: tokens.space(.iconTextGap)) {
                        HStack(spacing: tokens.space(.chipGap)) {
                            ForEach(kind.looks, id: \.self) { look in
                                IconGlyph(look.icon, font: .rowTitle).foregroundStyle(tokens.color(of: look))
                            }
                        }
                        Text(LocalizedStringKey(String("chipOrder.") + kind.rawValue))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
