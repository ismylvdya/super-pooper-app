import SwiftUI

struct ParentTaskPill: View {
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    let name: String

    var body: some View {
        NavigationLink(value: Route.task(name)) {
            HStack(spacing: tokens.space(.iconTextGap)) {
                Image(systemName: icons[.project])
                    .font(tokens.font(.chip))
                    .foregroundStyle(tokens.color(.secondaryText))
                FadingText(text: name, font: tokens.font(.rowTitle), lineHeight: tokens.uiFont(.rowTitle).lineHeight)
                    .foregroundStyle(tokens.color(.primaryText))
            }
            .padding(.horizontal, tokens.space(.searchFieldInset))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Capsule())
            .systemLook(.floatingCapsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("taskPage.parent")
    }
}
