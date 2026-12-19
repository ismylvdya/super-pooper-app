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
    @State private var selectedVersion: NoteVersion?
    @State private var confirmsMerge = false
    @State private var draft: String?
    @State private var isEditing = false
    @State private var isSaving = false

    var body: some View {
        content
            .screenBackground()
            .navigationTitle(noteName)
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .toolbar {
                if isEditing {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("conflicts.merge.compare") { isEditing = false }
                    }
                } else if draft != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("conflicts.merge") { isEditing = true }
                    }
                }
            }
            .task(id: reload) { await loadComparison() }
            .sheet(item: $selectedVersion) { version in
                versionActions(version)
            }
            .alert("conflicts.keep.title", isPresented: $confirmsMerge) {
                Button("conflicts.save") { if let draft { save(draft) } }
                Button("common.cancel", role: .cancel) {}
            } message: {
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
                    ConflictDiffView(comparison: comparison, calendar: model.calendar) {
                        selectedVersion = $0
                    }
                }
            }
        }
    }

    private var retryButton: some View {
        Button("conflicts.retry", action: reloadVersions)
            .buttonStyle(.bordered)
    }

    private func reloadVersions() {
        selectedVersion = nil
        review = .loading
        reload += 1
    }

    private func versionActions(_ version: NoteVersion) -> some View {
        NavigationStack {
            List {
                if isSaving {
                    ProgressView()
                } else if case .ready(let comparison) = review, comparison.canResolve, let text = version.text {
                    Section {
                        Button("conflicts.keep") { save(text) }
                            .accessibilityIdentifier("conflict.keep")
                        Button("conflicts.merge.start") {
                            selectedVersion = nil
                            draft = text
                            isEditing = true
                        }
                    } footer: {
                        Text("conflicts.keep.message")
                    }
                } else if version.contents == .missing {
                    Text("conflicts.missingVersion")
                } else {
                    Section {
                        Button("conflicts.retry", action: reloadVersions)
                    } footer: {
                        Text("conflicts.unavailableHint")
                    }
                }
            }
            .navigationTitle("conflicts.versionActions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { selectedVersion = nil }
                        .disabled(isSaving)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isSaving)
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
                Button("conflicts.merge.save") { confirmsMerge = true }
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
            selectedVersion = nil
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
