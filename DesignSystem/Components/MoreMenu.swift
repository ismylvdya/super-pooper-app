import SwiftUI

/// The bar's "…": a system menu of rarer things to do (a note's actions, Select mode's, a list's). Every "…" of the app
/// is this one, so they look and read the same.
struct MoreMenu<Content: View>: View {
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.vaultSyncInProgress) private var syncInProgress
    var accessibilityID = "more"
    @ViewBuilder let content: () -> Content

    var body: some View {
        if syncInProgress {
            ToolbarRefreshIndicator()
                .frame(width: tokens.size(.iconColumn), height: tokens.size(.iconColumn))
                .accessibilityIdentifier(accessibilityID)
                .accessibilityLabel(Text("sync.inProgress"))
        } else {
            Menu { content() } label: { Image(systemName: icons[.more]) }
                .tint(tokens.color(.accent))
                .accessibilityLabel(Text("common.more"))
                .accessibilityIdentifier(accessibilityID)
        }
    }
}

/// The same UIKit refresh control as a list, centered in a small, noninteractive scroll view.
private struct ToolbarRefreshIndicator: UIViewRepresentable {
    func makeUIView(context: Context) -> RefreshView { RefreshView() }

    func updateUIView(_ view: RefreshView, context: Context) {}

    final class RefreshView: UIView {
        private let scrollView = UIScrollView()
        private let refresh = UIRefreshControl()

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            isUserInteractionEnabled = false
            scrollView.contentInsetAdjustmentBehavior = .never
            scrollView.alwaysBounceVertical = true
            scrollView.showsVerticalScrollIndicator = false
            scrollView.refreshControl = refresh
            addSubview(scrollView)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { refresh.endRefreshing() } else { setNeedsLayout() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            scrollView.frame = bounds
            scrollView.contentSize = bounds.size
            guard window != nil, !bounds.isEmpty else { return }
            if !refresh.isRefreshing {
                refresh.beginRefreshing()
                scrollView.layoutIfNeeded()
            }
            let center = refresh.convert(CGPoint(x: refresh.bounds.midX, y: refresh.bounds.midY), to: scrollView)
            let reveal = CGPoint(x: 0, y: center.y - bounds.midY)
            if refresh.bounds.height > 0, scrollView.contentOffset != reveal {
                scrollView.setContentOffset(reveal, animated: false)
            }
        }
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
