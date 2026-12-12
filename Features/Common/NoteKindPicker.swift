import SwiftUI

/// The segmented control for choosing a note kind.
struct NoteKindPicker: View {
    static let order: [NoteKind] = [.task, .repeatable, .habit]
    let kinds: [NoteKind]
    @Binding var selection: NoteKind
    var compact = false
    @Environment(\.tokens) private var tokens

    var body: some View {
        Picker("newItem.kind", selection: $selection) {
            ForEach(Self.order.filter(kinds.contains), id: \.self) { kind in
                Text(LocalizedStringKey(compact && kind == .repeatable
                                         ? "newItem.kind.repeatable.short" : "newItem.kind." + kind.rawValue))
                    .tag(kind)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: compact ? tokens.size(.feelPicker) : nil)
        .accessibilityIdentifier("noteKind")
    }
}
