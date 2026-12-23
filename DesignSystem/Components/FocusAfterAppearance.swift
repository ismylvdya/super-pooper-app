import SwiftUI
import UIKit

@MainActor
final class PageFieldFocus {
    weak var field: UIView?
}

/// Raise the system keyboard after the page transition, once per page.
struct FocusAfterAppearance: UIViewControllerRepresentable {
    let focus: PageFieldFocus

    func makeUIViewController(context: Context) -> Controller { Controller(focus: focus) }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private let focus: PageFieldFocus
        private var didFocus = false

        init(focus: PageFieldFocus) {
            self.focus = focus
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !didFocus else { return }
            didFocus = focus.field?.becomeFirstResponder() == true
        }
    }
}
