import SwiftUI

/// A scrolling page with a native large navigation title and an optional editable name in its content.
struct PageScaffold<Content: View>: View {
    @Environment(\.tokens) private var tokens
    let title: String
    var titleView: AnyView?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: tokens.space(.groupGap)) {
                if let titleView { titleView }
                content
            }
            .padding(.horizontal, tokens.space(.screenHorizontal))
            .padding(.bottom, tokens.space(.screenBottom))
        }
        .screenBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .roundedNavigationTitle(centered: true)
    }
}
