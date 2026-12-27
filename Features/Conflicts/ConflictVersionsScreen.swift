import SwiftUI

struct ConflictVersionsScreen: View {
    private enum Review {
        case loading
        case failed
        case ready(ConflictComparison)
    }

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.tokens) private var tokens
    let noteName: String
    @State private var review: Review = .loading
    @State private var reload = 0
    @State private var pendingResolution: String?
    @State private var confirmsResolution = false
    @State private var draft: String?
    @State private var isEditing = false
    @State private var isSaving = false

    var body: some View {
        content
            .screenBackground()
            .navigationTitle(noteName)
            .navigationBarTitleDisplayMode(.inline)
            .roundedNavigationTitle()
            .disabled(isSaving)
            .overlay {
                if isSaving {
                    ProgressView()
                }
            }
            .toolbar {
                if isEditing {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("conflicts.merge.compare") { isEditing = false }
                    }
                } else if case .ready(let comparison) = review, comparison.canResolve, comparison.versions.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        mergeMenu(comparison)
                    }
                }
            }
            .task(id: reload) { await loadComparison() }
            .alert("conflicts.keep.title", isPresented: $confirmsResolution, presenting: pendingResolution) { text in
                Button("conflicts.save") {
                    pendingResolution = nil
                    save(text)
                }
                Button("common.cancel", role: .cancel) { pendingResolution = nil }
            } message: { _ in
                Text("conflicts.keep.message")
            }
    }

    @ViewBuilder private var content: some View {
        switch review {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            ContentUnavailableView {
                Label("conflicts.loadError", systemImage: "exclamationmark.icloud")
            } actions: {
                retryButton
            }
        case .ready(let comparison):
            if comparison.versions.count < 2 {
                ContentUnavailableView("conflicts.noLongerConflicted", systemImage: "checkmark.icloud")
            } else if isEditing {
                mergeEditor(canSave: comparison.canResolve)
            } else {
                VStack(spacing: 0) {
                    if !comparison.canResolve {
                        HStack {
                            Text("conflicts.unavailableHint").secondaryText(.hint)
                            Spacer()
                            retryButton
                        }
                        .padding(tokens.space(.chipHorizontal))
                    }
                    ConflictDiffView(comparison: comparison, calendar: model.calendar, keepVersion: confirmResolution)
                }
            }
        }
    }

    private var retryButton: some View {
        Button("conflicts.retry", action: reloadVersions)
            .buttonStyle(.bordered)
    }

    private func reloadVersions() {
        review = .loading
        reload += 1
    }

    private func mergeMenu(_ comparison: ConflictComparison) -> some View {
        Menu("conflicts.merge") {
            if draft != nil {
                Button("conflicts.merge") { isEditing = true }
            }
            Section("conflicts.merge.start") {
                ForEach(comparison.versions.indices, id: \.self) { index in
                    let version = comparison.versions[index]
                    if let text = version.text {
                        Button {
                            draft = text
                            isEditing = true
                        } label: {
                            Text(verbatim: version.conflictTitle)
                            if let modified = version.modified {
                                Text(DateText.format(modified, Date.FormatStyle(date: .abbreviated, time: .standard),
                                                     calendar: model.calendar))
                            }
                        }
                    }
                }
            }
        }
    }

    private func confirmResolution(_ text: String) {
        pendingResolution = text
        confirmsResolution = true
    }

    private func mergeEditor(canSave: Bool) -> some View {
        VStack(alignment: .leading, spacing: tokens.space(.titleDetailGap)) {
            Text("conflicts.merge.hint").secondaryText(.hint)
            TextEditor(text: Binding(get: { draft ?? "" }, set: { draft = $0 }))
                .font(tokens.font(.noteEditor))
                .accessibilityLabel(Text("conflicts.merge"))
            HStack {
                Button("conflicts.merge.discard", role: .cancel) {
                    isEditing = false
                    draft = nil
                }
                Spacer()
                Button("conflicts.merge.save") { if let draft { confirmResolution(draft) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
        }
        .padding(tokens.space(.screenHorizontal))
    }

    private func loadComparison() async {
        do {
            let versions = try await model.versions(of: noteName)
            let comparison = await Task.detached(priority: .userInitiated) {
                ConflictComparison(versions: versions)
            }.value
            if !Task.isCancelled { review = .ready(comparison) }
        } catch {
            if !Task.isCancelled { review = .failed }
        }
    }

    private func save(_ text: String) {
        guard case .ready(let comparison) = review, comparison.canResolve else { return }
        isSaving = true
        Task {
            let saved = await model.resolveConflict(text, of: noteName, basedOn: comparison.versions)
            if saved {
                router.popToRoot()
            } else {
                isEditing = false
                await loadComparison()
            }
            isSaving = false
        }
    }
}

struct ConflictComparison: Sendable {
    let versions: [NoteVersion]
    let diff: ConflictDiff
    var canResolve: Bool { NoteVersion.canResolve(versions) }

    init(versions: [NoteVersion]) {
        self.versions = versions
        diff = ConflictDiff(texts: versions.map(\.comparisonText))
    }
}
