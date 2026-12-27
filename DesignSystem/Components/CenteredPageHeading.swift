import SwiftUI

struct CenteredPageHeading<Content: View>: View {
    @Environment(\.tokens) private var tokens
    let onHeightChange: (CGFloat) -> Void
    @ViewBuilder let content: Content

    var body: some View {
        content
            .font(tokens.font(.pageTitle))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeightChange($0) }
    }
}

struct PageHeadingText: View {
    @Environment(\.titleHold) private var titleHold
    let title: String

    var body: some View {
        Text(verbatim: title)
            .accessibilityAddTraits(.isHeader)
            .onLongPressGesture { titleHold?.run() }
    }
}

extension View {
    func compactPageTitle(_ title: String, isVisible: Bool) -> some View {
        modifier(CompactPageTitle(title: title, isVisible: isVisible))
    }
}

private struct CompactPageTitle: ViewModifier {
    @Environment(\.tokens) private var tokens
    let title: String
    let isVisible: Bool

    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(verbatim: title)
                        .font(tokens.font(.navTitle))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .opacity(isVisible ? 1 : 0)
                        .offset(y: isVisible ? 0 : tokens.space(.titleDetailGap))
                        .blur(radius: isVisible ? 0 : tokens.space(.chipGap))
                        .animation(.easeInOut(duration: tokens.duration(.titleColorAnimation)), value: isVisible)
                        .accessibilityHidden(!isVisible)
                        .allowsHitTesting(false)
                }
            }
    }
}
