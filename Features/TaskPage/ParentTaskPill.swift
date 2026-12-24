import SwiftUI

struct ParentTaskPill: View {
    @Environment(Router.self) private var router
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.titleHold) private var titleHold
    let name: String

    var body: some View {
        Button(action: openParent) {
            HStack(spacing: tokens.space(.iconTextGap)) {
                Image(systemName: icons[.project])
                    .font(tokens.font(.chip))
                    .foregroundStyle(tokens.color(.secondaryText))
                FadingText(text: name, font: tokens.font(.rowTitle), lineHeight: tokens.uiFont(.rowTitle).lineHeight)
                    .foregroundStyle(tokens.color(.primaryText))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .highPriorityGesture(LongPressGesture().onEnded { _ in titleHold?.run() }, isEnabled: titleHold != nil)
        .accessibilityAction(named: Text("search.title")) { titleHold?.run() }
        .accessibilityIdentifier("taskPage.parent")
    }

    private func openParent() {
        router.open(.task(name))
    }
}
