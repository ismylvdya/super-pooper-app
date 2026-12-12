import SwiftUI
import UIKit

/// Styles the system back button through the preceding item's public appearance.
struct BackButtonTint: UIViewControllerRepresentable {
    let color: UIColor?

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.color = color
        controller.apply()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.restore()
    }

    final class Controller: UIViewController {
        var color: UIColor?
        private weak var previous: UINavigationItem?
        private var original: UIBarButtonItem?
        private var styled: UIBarButtonItem?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            restore()
        }

        func apply() {
            guard let color else { restore(); return }
            guard let navigationController else { return }
            let stack = navigationController.viewControllers
            var owner = parent
            while let candidate = owner, !stack.contains(candidate) { owner = candidate.parent }
            guard let owner, owner === navigationController.topViewController,
                  let index = stack.firstIndex(of: owner), index > 0 else { return }
            let item = stack[index - 1].navigationItem
            if previous === item, item.backBarButtonItem === styled, styled?.tintColor == color { return }
            restore()
            let button = UIBarButtonItem(title: item.backBarButtonItem?.title, style: .prominent, target: nil, action: nil)
            button.tintColor = color
            original = item.backBarButtonItem
            previous = item
            styled = button
            item.backBarButtonItem = button
        }

        func restore() {
            if let previous, let styled, previous.backBarButtonItem === styled {
                previous.backBarButtonItem = original
            }
            previous = nil
            original = nil
            styled = nil
        }
    }
}
