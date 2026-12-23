import ListEngineChumbulev
import MenuEngineChumbulev
import SwiftUI

/// A left swipe asks before deleting the note permanently. The context menu also offers Restore.
struct TrashScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.actions) private var registry
    @Environment(Router.self) private var router
    /// Shown as the search's results (`SearchPage`): the notes matching it, without the title and bar items.
    var searchQuery: String?
    @State private var confirmation: Confirmation?

    private enum Confirmation {
        case erase
        case note(TrashedNote)

        var title: LocalizedStringKey {
            switch self {
            case .erase: "trash.erase.title"
            case .note: "trash.delete.title"
            }
        }
    }

    var body: some View {
        let notes = model.trashedNotes.filter { SearchMatcher.matches($0.name, searchQuery ?? "") }
        Group {
            if searchQuery == nil {
                EnginePageScaffold(title: L10n.string("trash.title")) { header, onScroll in
                    list(notes, header: header, onScroll: onScroll)
                }
                .searchOnTitleHold { router.open(.search(.trash)) }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        PageMoreMenu(search: { router.open(.search(.trash)) }, accessibilityID: "trash.more", includesSettings: true,
                                     afterHistory: {
                            [[MenuAction(title: L10n.string("trash.erase"), icon: AppMenuStyle.icon(icons[.trash]),
                                         tint: tokens.uiColor(.destructive),
                                         accessibilityID: "trash.more.erase", run: { confirmation = .erase })]]
                        })
                    }
                }
            } else {
                list(notes)
            }
        }
        .task { await model.refreshTrash() }
        .alert(confirmation?.title ?? "trash.delete.title", isPresented: Binding(presenting: $confirmation),
               presenting: confirmation) { selected in
            switch selected {
            case .erase:
                Button("trash.erase", role: .destructive) { Task { await model.eraseTrash() } }
            case .note(let note):
                Button("trash.delete", role: .destructive) { Task { await model.deletePermanently(note) } }
            }
            Button("common.cancel", role: .cancel) {}
        } message: { selected in
            switch selected {
            case .erase: Text("trash.erase.message")
            case .note(let note): Text(L10n.format("trash.delete.message", note.name))
            }
        }
    }

    private func list(_ notes: [TrashedNote], header: AnyView? = nil, onScroll: ((CGFloat) -> Void)? = nil) -> some View {
        ReorderableList(sections: .constant([ListSection(id: "trash", title: "", items: notes)]), look: "lists",
                        actions: menu, swipes: swipes, features: .filedNotes,
                        onTap: { router.open(.trashedTask($0.id)) },
                        onScroll: onScroll, header: header,
                        footer: AnyView(PlateHint(text: Text(model.trashedNotes.isEmpty ? "trash.empty" : "trash.hint"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, ListTheme.app.rows.sideInset))) { note in
            TrashRow(note: note)
        }
        .ignoresSafeArea()
    }

    private func menu(_ note: TrashedNote) -> [ListAction] {
        let restore = registry.definition(.restoreFromTrash)
        return [
            ListAction(title: L10n.string("trash.restore"), icon: .app(restore.icon)) {
                Task { await model.restore(note) }
            },
            ListAction(title: L10n.string("trash.delete"), icon: .app(icons[.trash]), tone: .destructive) {
                confirmation = .note(note)
            },
        ]
    }

    private func swipes(_ note: TrashedNote) -> ListSwipes {
        ListSwipes(trailing: ListSwipe(title: L10n.string("trash.delete"), icon: .app(icons[.trash]),
                                      color: ThemeColor(tokens.uiColor(.destructive))) {
            confirmation = .note(note)
        })
    }
}

/// One trashed note: its name, and when it was moved to the trash.
private struct TrashRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tokens) private var tokens
    let note: TrashedNote

    @Environment(\.icons) private var icons

    var body: some View {
        let indicators = note.task.map {
            RowChip.listChips(for: DayItem(listed: $0), order: [.date, .description], context: model.context(),
                              icons: icons, tokens: tokens)
        } ?? RowChip.listChips(note.hasDescription ? [RowChip(kind: .description, look: .description)] : [],
                              icons: icons, tokens: tokens)
        let date = note.trashedAt.map { value in
            ListChip(kind: "day", content: .text(DateText.format(value, Date.FormatStyle(date: .abbreviated, time: .shortened),
                                                               calendar: model.calendar)),
                     color: ThemeColor(tokens.uiColor(.secondaryText)))
        }
        ListRowContent(title: note.name, chips: indicators + [date].compactMap { $0 })
    }
}
