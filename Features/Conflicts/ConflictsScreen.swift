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

/// Review the saved versions and choose one or edit a merged copy.
struct ConflictVersionsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.tokens) private var tokens
    let noteName: String
    @State private var versions: [NoteVersion] = []
    @State private var resolution: String?
    @State private var draft = ""
    @State private var isEditing = false
    @State private var isSaving = false

    var body: some View {
        PageScaffold(title: noteName) {
            if isEditing {
                PlateSection(header: Text("conflicts.merge"), hint: Text("conflicts.merge.hint")) {
                    TextEditor(text: $draft)
                        .font(tokens.font(.noteEditor))
                        .frame(minHeight: 200)
                    Button("conflicts.merge.save") { resolution = draft }
                        .buttonStyle(.borderedProminent)
                }
            }
            ForEach(versions) { version in
                PlateSection(header: Text(verbatim: title(version)), hint: Text(verbatim: detail(version))) {
                    Text(version.text)
                        .font(tokens.font(.noteEditor))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Button("conflicts.keep") { resolution = version.text }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("conflict.keep.\(version.id)")
                    Button("conflicts.merge.start") {
                        draft = version.text
                        isEditing = true
                    }
                    .disabled(isEditing)
                }
            }
        }
        .disabled(isSaving)
        .task(id: noteName) { versions = await model.versions(of: noteName) }
        .alert("conflicts.keep.title", isPresented: Binding(presenting: $resolution),
               presenting: resolution) { text in
            Button("conflicts.save") {
                let reviewed = versions
                isSaving = true
                Task {
                    if await model.resolveConflict(text, of: noteName, basedOn: reviewed) {
                        router.popToRoot()
                    } else {
                        versions = await model.versions(of: noteName)
                    }
                    isSaving = false
                }
            }
            Button("common.cancel", role: .cancel) {}
        } message: { _ in
            Text("conflicts.keep.message")
        }
    }

    private func title(_ version: NoteVersion) -> String {
        version.isCurrent ? L10n.string("conflicts.current") : L10n.format("conflicts.other", version.device ?? L10n.string("conflicts.unknownDevice"))
    }

    private func detail(_ version: NoteVersion) -> String {
        version.modified.map { L10n.format("conflicts.saved", DateText.format($0, Date.FormatStyle(date: .abbreviated, time: .standard), calendar: model.calendar)) } ?? ""
    }
}
