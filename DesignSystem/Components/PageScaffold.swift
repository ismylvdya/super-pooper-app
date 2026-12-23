import SwiftUI

/// A page with the manifest title: SF Rounded Bold 34 centered above the content; when it
/// scrolls away, the same title appears in the bar (shrinking to fit between the bar buttons).
struct PageScaffold<Content: View>: View {
    @Environment(\.tokens) private var tokens
    let title: String
    var isNested = true
    /// Replaces the large title (an editable name, for example); the bar title still shows `title`.
    var titleView: AnyView?
    /// Replaces the title between the navigation bar buttons, for example with a parent link.
    var barTitleView: AnyView?
    @ViewBuilder let content: Content
    @State private var titleHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: tokens.space(.groupGap)) {
                LargePageTitle(isNested: isNested, height: $titleHeight) {
                    if let titleView { titleView } else { Text(title) }
                }
                .transformEnvironment(\.titleHold) { if titleView != nil { $0 = nil } }
                content
            }
            .padding(.horizontal, tokens.space(.screenHorizontal))
            .padding(.bottom, tokens.space(.screenBottom))
        }
        .screenBackground()
        .titleScrollsIntoBar(title, titleHeight: titleHeight, replacement: barTitleView)
    }
}
