import SwiftUI
import UIKit

extension View {
    func roundedNavigationTitle() -> some View {
        modifier(RoundedNavigationTitle())
    }
}

private struct RoundedNavigationTitle: ViewModifier {
    @Environment(\.tokens) private var tokens

    func body(content: Content) -> some View {
        content.background {
            NavigationTitleStyle(inlineFont: tokens.uiFont(.navTitle))
                .frame(width: 0, height: 0)
        }
    }
}

private struct NavigationTitleStyle: UIViewRepresentable {
    let inlineFont: UIFont

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ view: Anchor, context: Context) {
        view.style = self
        view.applyStyle()
    }

    final class Anchor: UIView {
        var style: NavigationTitleStyle?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyStyle()
        }

        func applyStyle() {
            guard window != nil, let style, let page = navigationStackPage,
                  let bar = page.navigationController?.navigationBar else { return }
            let item = page.navigationItem
            let standard = item.standardAppearance ?? bar.standardAppearance
            let edge: UINavigationBarAppearance
            if let existing = item.scrollEdgeAppearance ?? bar.scrollEdgeAppearance {
                edge = existing
            } else {
                edge = UINavigationBarAppearance()
                edge.configureWithTransparentBackground()
            }
            if let styled = style.updatedAppearance(standard) { item.standardAppearance = styled }
            if let styled = style.updatedAppearance(edge) { item.scrollEdgeAppearance = styled }
            if let compact = item.compactAppearance ?? bar.compactAppearance,
               let styled = style.updatedAppearance(compact) {
                item.compactAppearance = styled
            }
            if let compactEdge = item.compactScrollEdgeAppearance ?? bar.compactScrollEdgeAppearance,
               let styled = style.updatedAppearance(compactEdge) {
                item.compactScrollEdgeAppearance = styled
            }
        }
    }

    private func updatedAppearance(_ appearance: UINavigationBarAppearance) -> UINavigationBarAppearance? {
        guard (appearance.titleTextAttributes[.font] as? UIFont) != inlineFont else { return nil }
        let styled = UINavigationBarAppearance(barAppearance: appearance)
        styled.titleTextAttributes[.font] = inlineFont
        return styled
    }
}

extension UIView {
    var navigationStackPage: UIViewController? {
        var responder: UIResponder? = self
        while let next = responder?.next {
            var page = next as? UIViewController
            while let candidate = page {
                if let stack = candidate.navigationController, stack.viewControllers.contains(candidate) { return candidate }
                page = candidate.parent
            }
            responder = next
        }
        return nil
    }
}
