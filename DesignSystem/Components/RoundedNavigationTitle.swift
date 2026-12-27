import SwiftUI
import UIKit

extension View {
    func roundedNavigationTitle(centered: Bool = false) -> some View {
        modifier(RoundedNavigationTitle(centered: centered))
    }
}

private struct RoundedNavigationTitle: ViewModifier {
    @Environment(\.tokens) private var tokens
    let centered: Bool

    func body(content: Content) -> some View {
        content.background {
            NavigationTitleStyle(inlineFont: tokens.uiFont(.navTitle), largeFont: tokens.uiFont(.pageTitle), centered: centered)
                .frame(width: 0, height: 0)
        }
    }
}

private struct NavigationTitleStyle: UIViewRepresentable {
    let inlineFont: UIFont
    let largeFont: UIFont
    let centered: Bool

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
            if #available(iOS 27.2, *), style.centered, item.titleAlignment != .center {
                item.titleAlignment = .center
            }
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
        guard (appearance.titleTextAttributes[.font] as? UIFont) != inlineFont
                || (appearance.largeTitleTextAttributes[.font] as? UIFont) != largeFont else { return nil }
        let styled = UINavigationBarAppearance(barAppearance: appearance)
        styled.titleTextAttributes[.font] = inlineFont
        styled.largeTitleTextAttributes[.font] = largeFont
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
