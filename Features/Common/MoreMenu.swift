import MenuEngineChumbulev
import SwiftUI

/// The bar's "…": a menu of rarer things to do (a note's actions, Select mode's, a list's). Every "…" of the app
/// is this one, so they look and read the same.
struct MoreMenu: View {
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.vaultSyncInProgress) private var syncInProgress
    var accessibilityID = "more"
    let content: () -> [MenuAction]

    var body: some View {
        if syncInProgress {
            ToolbarRefreshIndicator()
                .frame(width: tokens.size(.iconColumn), height: tokens.size(.iconColumn))
                .accessibilityIdentifier(accessibilityID)
                .accessibilityLabel(Text("sync.inProgress"))
        } else {
            MenuBubbleButton(toolbarItemID: accessibilityID, actions: content) { Image(systemName: icons[.more]) }
                .tint(tokens.color(.accent))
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
