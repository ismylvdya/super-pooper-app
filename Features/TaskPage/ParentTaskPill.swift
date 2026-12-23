import SwiftUI

struct ParentTaskPill: View {
    @Environment(Router.self) private var router
    @Environment(\.tokens) private var tokens
    @Environment(\.icons) private var icons
    @Environment(\.titleHold) private var titleHold
    let name: String

    var body: some View {
        HStack(spacing: tokens.space(.iconTextGap)) {
            Image(systemName: icons[.project])
                .font(tokens.font(.chip))
                .foregroundStyle(tokens.color(.secondaryText))
            FadingText(text: name, font: tokens.font(.rowTitle), lineHeight: tokens.uiFont(.rowTitle).lineHeight)
                .foregroundStyle(tokens.color(.primaryText))
        }
        .padding(.horizontal, tokens.space(.searchFieldInset))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .systemLook(.floatingCapsule)
        .contentShape(Rectangle())
        .gesture(LongPressGesture().exclusively(before: TapGesture()).onEnded { gesture in
            switch gesture {
            case .first: titleHold?.run()
            case .second: openParent()
            }
        })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openParent() }
        .accessibilityAction(named: Text("search.title")) { titleHold?.run() }
        .accessibilityIdentifier("taskPage.parent")
    }

    private func openParent() {
        router.open(.task(name))
    }
}
