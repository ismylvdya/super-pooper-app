import SwiftUI
import UIKit

/// A custom back button hides the UIKit button, whose default gesture delegate checks that button.
struct BackSwipe: UIViewRepresentable {
    let isAllowed: Bool

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ view: Anchor, context: Context) {
        view.isAllowed = isAllowed
        view.updateGesture()
    }

    static func dismantleUIView(_ view: Anchor, coordinator: ()) {
        view.unregister()
    }

    final class Anchor: UIView {
        var isAllowed = true
        private weak var page: UIViewController?
        private weak var policy: BackSwipePolicy?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { unregister() } else { updateGesture() }
        }

        func updateGesture() {
            // SwiftUI updates the navigation item and its back button in this pass.
            DispatchQueue.main.async { [weak self] in
                guard let self, window != nil, let page = navigationStackPage,
                      let stack = page.navigationController, let gesture = stack.interactivePopGestureRecognizer else { return }
                if self.page !== page { unregister() }
                let policy = BackSwipePolicy.install(on: gesture, stack: stack)
                self.page = page
                self.policy = policy
                policy.setAllowed(isAllowed, for: page)
            }
        }

        func unregister() {
            if let page { policy?.remove(page) }
            page = nil
            policy = nil
        }
    }
}

@MainActor
private final class BackSwipePolicy: NSObject, UIGestureRecognizerDelegate {
    private static var association: UInt8 = 0
    private weak var stack: UINavigationController?
    private weak var gesture: UIGestureRecognizer?
    private weak var previousDelegate: (any UIGestureRecognizerDelegate)?
    private let wasEnabled: Bool
    private let pages = NSMapTable<UIViewController, NSNumber>.weakToStrongObjects()

    private init(gesture: UIGestureRecognizer, stack: UINavigationController) {
        self.stack = stack
        self.gesture = gesture
        previousDelegate = gesture.delegate
        wasEnabled = gesture.isEnabled
    }

    static func install(on gesture: UIGestureRecognizer, stack: UINavigationController) -> BackSwipePolicy {
        if let policy = objc_getAssociatedObject(gesture, &association) as? BackSwipePolicy { return policy }
        let policy = BackSwipePolicy(gesture: gesture, stack: stack)
        objc_setAssociatedObject(gesture, &association, policy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return policy
    }

    func setAllowed(_ allowed: Bool, for page: UIViewController) {
        pages.setObject(NSNumber(value: allowed), forKey: page)
        guard let gesture, stack?.topViewController === page else { return }
        if gesture.delegate !== self { gesture.delegate = self }
        if allowed, !gesture.isEnabled { gesture.isEnabled = true }
    }

    func remove(_ page: UIViewController) {
        pages.removeObject(forKey: page)
        guard pages.count == 0, let gesture else { return }
        if gesture.delegate === self {
            gesture.delegate = previousDelegate
            gesture.isEnabled = wasEnabled
        }
        objc_setAssociatedObject(gesture, &Self.association, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let stack, stack.viewControllers.count > 1, let top = stack.topViewController else { return false }
        guard let allowed = pages.object(forKey: top) else {
            return previousDelegate?.gestureRecognizerShouldBegin?(gestureRecognizer) ?? true
        }
        return allowed.boolValue && stack.transitionCoordinator == nil
    }
}
