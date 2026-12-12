import SwiftUI

/// The slider at the top of a note's page that says what it is (`NoteKind`), in one order, from the plainest to the most
/// kept track of: a new note's page offers all three, a habit's or repeatable task's page the last two.
struct NoteKindPicker: View {
    static let order: [NoteKind] = [.task, .repeatable, .habit]
    let kinds: [NoteKind]
    @Binding var selection: NoteKind
    var showsIcons = false
    @Environment(\.icons) private var icons
    @Environment(\.tokens) private var tokens

    var body: some View {
        Picker("newItem.kind", selection: $selection) {
            ForEach(Self.order.filter(kinds.contains), id: \.self) { kind in
                let title = L10n.string("newItem.kind." + kind.rawValue)
                if showsIcons {
                    Image(systemName: icons[kind == .habit ? .habit : .repeatableTask])
                        .accessibilityLabel(Text(title))
                        .tag(kind)
                } else {
                    Text(title).tag(kind)
                }
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: showsIcons ? tokens.size(.feelPicker) : nil)
        .accessibilityIdentifier("noteKind")
    }
}
