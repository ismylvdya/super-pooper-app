import SwiftUI

struct PageScaffold<Content: View>: View {
    @Environment(\.tokens) private var tokens
    let title: String
    var titleView: AnyView?
    @ViewBuilder let content: Content
    @State private var titleHeight: CGFloat = 0
    @State private var showsCompactTitle = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: tokens.space(.groupGap)) {
                CenteredPageHeading(onHeightChange: { titleHeight = $0 }) {
                    if let titleView { titleView } else { PageHeadingText(title: title) }
                }
                content
            }
            .padding(.horizontal, tokens.space(.screenHorizontal))
            .padding(.bottom, tokens.space(.screenBottom))
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            titleHeight > 0 && geometry.contentOffset.y + geometry.contentInsets.top >= titleHeight
        } action: { _, visible in
            showsCompactTitle = visible
        }
        .screenBackground()
        .compactPageTitle(title, isVisible: showsCompactTitle)
    }
}
