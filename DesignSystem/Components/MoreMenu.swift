import SwiftUI

/// The bar's "…": a system menu of rarer things to do (a note's actions, Select mode's, a list's). Every "…" of the app
/// is this one, so they look and read the same.
struct MoreMenu<Content: View>: View {
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.vaultSyncInProgress) private var syncInProgress
    var accessibilityID = "more"
    var isAvailable = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        if syncInProgress {
            ToolbarRefreshIndicator()
                .frame(width: tokens.size(.iconColumn), height: tokens.size(.iconColumn))
                .accessibilityIdentifier(accessibilityID)
                .accessibilityLabel(Text("sync.inProgress"))
        } else if isAvailable {
            Menu { content() } label: { Image(systemName: icons[.more]) }
                .tint(tokens.color(.accent))
                .accessibilityLabel(Text("common.more"))
                .accessibilityIdentifier(accessibilityID)
        } else {
            Button {} label: { Image(systemName: icons[.more]) }
                .disabled(true)
                .accessibilityLabel(Text("common.more"))
                .accessibilityIdentifier(accessibilityID)
        }
    }
}

private struct ToolbarRefreshIndicator: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme

    private var ink: UIColor { colorScheme == .dark ? .white : .black }

    func makeUIView(context: Context) -> UIActivityIndicatorView {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.color = ink
        indicator.startAnimating()
        return indicator
    }

    func updateUIView(_ indicator: UIActivityIndicatorView, context: Context) {
        indicator.color = ink
    }
}

extension EnvironmentValues {
    @Entry var vaultSyncInProgress = false
}

/// A menu keeps template icons bright on disabled rows. Give the unavailable icon the same dim color as its title.
struct AvailabilityMenuButton: View {
    @Environment(\.icons) private var icons
    @Environment(\.tokens) private var tokens
    let title: LocalizedStringKey
    let icon: Icon
    let isEnabled: Bool
    let action: () async -> Void

    var body: some View {
        Button { Task { await action() } } label: {
            Label {
                Text(title)
            } icon: {
                if isEnabled {
                    Image(systemName: icons[icon])
                } else if let dim = UIImage(systemName: icons[icon])?.withTintColor(tokens.uiColor(.tertiaryText), renderingMode: .alwaysOriginal) {
                    Image(uiImage: dim)
                }
            }
        }
        .disabled(!isEnabled)
    }
}
