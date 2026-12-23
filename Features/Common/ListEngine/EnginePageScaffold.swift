import SwiftUI

/// The PageScaffold title, with the list engine providing the scrolling content.
struct EnginePageScaffold<Content: View>: View {
    @Environment(\.tokens) private var tokens
    @Environment(\.titleHold) private var titleHold
    let title: String
    var isNested = true
    @ViewBuilder let content: (AnyView, @escaping (CGFloat) -> Void) -> Content
    @State private var titleHeight: CGFloat = 0
    @State private var largeTitleIsVisible = true

    var body: some View {
        content(AnyView(header), updateTitleVisibility)
            .pageBarTitle(title, largeTitleIsVisible: largeTitleIsVisible)
    }

    private var header: some View {
        LargePageTitle(isNested: isNested, height: $titleHeight) { Text(title) }
            .padding(.horizontal, tokens.space(.screenHorizontal))
            .padding(.bottom, tokens.space(.groupGap))
            .environment(\.tokens, tokens)
            .environment(\.titleHold, titleHold)
    }

    private func updateTitleVisibility(_ offset: CGFloat) {
        let visible = tokens.showsLargeTitle(height: titleHeight, scrolledBy: offset)
        tokens.updateLargeTitleVisibility($largeTitleIsVisible, to: visible)
    }
}
