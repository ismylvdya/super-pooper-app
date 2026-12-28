import SwiftUI

struct EnginePageScaffold<Content: View>: View {
    @Environment(\.tokens) private var tokens
    @Environment(\.titleHold) private var titleHold
    let title: String
    @ViewBuilder let content: (AnyView, @escaping (CGFloat) -> Void) -> Content
    @State private var titleHeight: CGFloat = 0
    @State private var showsCompactTitle = false

    var body: some View {
        content(AnyView(header)) { offset in
            let visible = titleHeight > 0 && offset >= titleHeight
            if visible != showsCompactTitle { showsCompactTitle = visible }
        }
        .ignoresSafeArea()
        .compactPageTitle(title, isVisible: showsCompactTitle)
    }

    private var header: some View {
        CenteredPageHeading(onHeightChange: { titleHeight = $0 }) {
            PageHeadingText(title: title)
        }
        .padding(.horizontal, tokens.space(.screenHorizontal))
        .padding(.bottom, tokens.space(.groupGap))
        .environment(\.tokens, tokens)
        .environment(\.titleHold, titleHold)
    }
}
