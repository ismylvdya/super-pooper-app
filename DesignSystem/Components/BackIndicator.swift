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
                let glyph = fitted(image, to: appearance.backIndicatorImage)
                appearance.setBackIndicatorImage(glyph, transitionMaskImage: glyph)
                destination[keyPath: key] = appearance
            }
        }

        private func fitted(_ image: UIImage, to reference: UIImage) -> UIImage {
            let size = reference.size
            guard size.width > 0, size.height > 0, image.size.width > 0, image.size.height > 0 else { return image }
            let scale = min(1, size.width / image.size.width, size.height / image.size.height)
            let width = image.size.width * scale
            let height = image.size.height * scale
            let rect = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
            return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: rect) }
                .withAlignmentRectInsets(reference.alignmentRectInsets)
                .withRenderingMode(image.renderingMode)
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
