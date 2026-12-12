import SwiftUI
import UIKit

/// Changes the system back indicator on this destination without replacing its button or interactive pop.
struct BackIndicator: UIViewControllerRepresentable {
    let image: UIImage?

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.image = image
        controller.apply()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.restore()
    }

    final class Controller: UIViewController {
        var image: UIImage?
        private weak var item: UINavigationItem?
        private var saved: [(Appearance, UINavigationBarAppearance?)] = []
        private var installedImage: UIImage?

        private typealias Appearance = ReferenceWritableKeyPath<UINavigationItem, UINavigationBarAppearance?>

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        func apply() {
            guard let image else { restore(); return }
            guard let navigationController else { return }
            var owner = parent
            while let candidate = owner, !navigationController.viewControllers.contains(candidate) { owner = candidate.parent }
            guard let destination = owner?.navigationItem else { return }
            if item === destination, image == installedImage { return }
            restore()
            item = destination
            installedImage = image
            let bar = navigationController.navigationBar
            let appearances: [(Appearance, UINavigationBarAppearance)] = [
                (\.standardAppearance, bar.standardAppearance),
                (\.scrollEdgeAppearance, bar.scrollEdgeAppearance ?? bar.standardAppearance),
                (\.compactAppearance, bar.compactAppearance ?? bar.standardAppearance),
                (\.compactScrollEdgeAppearance, bar.compactScrollEdgeAppearance ?? bar.compactAppearance ?? bar.standardAppearance),
            ]
            for (key, fallback) in appearances {
                let previous = destination[keyPath: key]
                saved.append((key, previous))
                let appearance = (previous ?? fallback).copy()
                appearance.setBackIndicatorImage(image, transitionMaskImage: image)
                destination[keyPath: key] = appearance
            }
        }

        func restore() {
            if let item {
                for (key, previous) in saved { item[keyPath: key] = previous }
            }
            saved = []
            item = nil
            installedImage = nil
        }
    }
}
