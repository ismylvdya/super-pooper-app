import SwiftUI
import UIKit

/// A page's Back action with the same prominent glass treatment as a system Done button.
struct BackButtonTint: UIViewControllerRepresentable {
    let background: UIColor?
    let diameter: CGFloat
    let onBack: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.configure(background: background, diameter: diameter, onBack: onBack)
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.restore()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        private let button = UIButton()
        private var constraints: [NSLayoutConstraint] = []
        private var onBack: (() -> Void)?
        private weak var owner: UIViewController?
        private weak var edgeSwipe: UIGestureRecognizer?
        private weak var originalDelegate: UIGestureRecognizerDelegate?
        private var originalSwipeEnabled = false
        private var originalItems: [UIBarButtonItem]?
        private lazy var item: UIBarButtonItem = {
            let item = UIBarButtonItem(customView: button)
            item.hidesSharedBackground = true
            return item
        }()

        override func viewDidLoad() {
            super.viewDidLoad()
            button.accessibilityLabel = L10n.string("common.back")
            button.addAction(UIAction { [weak self] _ in self?.onBack?() }, for: .touchUpInside)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            restore()
        }

        func configure(background: UIColor?, diameter: CGFloat, onBack: @escaping () -> Void) {
            self.onBack = onBack
            if constraints.isEmpty {
                button.translatesAutoresizingMaskIntoConstraints = false
                constraints = [button.widthAnchor.constraint(equalToConstant: diameter),
                               button.heightAnchor.constraint(equalToConstant: diameter)]
                NSLayoutConstraint.activate(constraints)
            } else {
                for constraint in constraints { constraint.constant = diameter }
            }

            var configuration: UIButton.Configuration = background == nil ? .glass() : .prominentGlass()
            configuration.cornerStyle = .capsule
            configuration.contentInsets = .zero
            configuration.baseBackgroundColor = background
            configuration.baseForegroundColor = background == nil ? .label : .white
            let chevron = UIImage(systemName: "chevron.backward")
            configuration.image = background == nil ? chevron : chevron?.withTintColor(.white, renderingMode: .alwaysOriginal)
            button.tintColor = background ?? .label
            button.configuration = configuration
            if let owner { installItem(on: owner.navigationItem) }
        }

        private func install() {
            guard owner == nil, let navigationController, navigationController.viewControllers.count > 1 else { return }
            var destination = parent
            while let candidate = destination, !navigationController.viewControllers.contains(candidate) {
                destination = candidate.parent
            }
            guard let destination, destination === navigationController.topViewController else { return }
            owner = destination
            installItem(on: destination.navigationItem)

            // UIKit normally gates the leading-edge recognizer on its own Back item.
            if let gesture = navigationController.interactivePopGestureRecognizer {
                edgeSwipe = gesture
                let previous = gesture.delegate as? Controller
                originalSwipeEnabled = previous?.originalSwipeEnabled ?? gesture.isEnabled
                originalDelegate = previous == nil ? gesture.delegate : previous?.originalDelegate
                gesture.delegate = self
                gesture.isEnabled = true
            }
        }

        private func installItem(on navigationItem: UINavigationItem) {
            guard navigationItem.leftBarButtonItems?.first !== item else { return }
            originalItems = navigationItem.leftBarButtonItems
            navigationItem.leftBarButtonItems = [item] + (originalItems ?? [])
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let owner, let navigation = owner.navigationController else { return false }
            return navigation.topViewController === owner && navigation.viewControllers.count > 1
                && navigation.transitionCoordinator == nil
        }

        func restore() {
            if let owner, owner.navigationItem.leftBarButtonItems?.first === item {
                owner.navigationItem.leftBarButtonItems = originalItems
            }
            if let edgeSwipe, edgeSwipe.delegate === self {
                edgeSwipe.delegate = originalDelegate
                edgeSwipe.isEnabled = originalSwipeEnabled
            }
            owner = nil
            originalItems = nil
            edgeSwipe = nil
            originalDelegate = nil
        }
    }
}
