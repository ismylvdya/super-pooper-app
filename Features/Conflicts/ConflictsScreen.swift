import SwiftUI

/// Markdown and habit settings files with unresolved iCloud versions.
struct ConflictsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tokens) private var tokens

    var body: some View {
        PageScaffold(title: L10n.string("conflicts.title")) {
            if model.conflictedNotes.isEmpty {
                Text("conflicts.empty").secondaryText(.hint)
            } else {
                PlateSection(header: nil, hint: "conflicts.hint") {
                    ForEach(model.conflictedNotes, id: \.self) { name in
                        NavigationLink(value: Route.conflict(name)) {
                            PlateRow(icon: .problem, title: Text(verbatim: name), tint: tokens.color(.warning)) { DisclosureAccessory() }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
