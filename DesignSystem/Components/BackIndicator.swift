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
            let configuration = reference.symbolConfiguration ?? UIImage.SymbolConfiguration(weight: .semibold)
            let symbol = image.applyingSymbolConfiguration(configuration) ?? image
            let resolution = max(traitCollection.displayScale, reference.scale)
            let referenceInk = InkBounds.of(reference, scale: resolution)
            let symbolInk = InkBounds.of(symbol, scale: resolution)
            guard !referenceInk.isEmpty, !symbolInk.isEmpty else { return symbol }

            let scale = referenceInk.height / symbolInk.height
            let origin = CGPoint(x: referenceInk.midX - symbolInk.midX * scale,
                                 y: referenceInk.midY - symbolInk.midY * scale)
            let drawing = CGRect(origin: origin, size: CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale))
            let ink = CGRect(x: origin.x + symbolInk.minX * scale, y: origin.y + symbolInk.minY * scale,
                             width: symbolInk.width * scale, height: symbolInk.height * scale)
            let canvas = CGRect(origin: .zero, size: reference.size).union(ink)

            // The wider checkmark keeps the arrow's alignment rectangle in the navigation bar.
            var alignment = reference.alignmentRectInsets
            alignment.left -= canvas.minX
            alignment.right += canvas.maxX - reference.size.width
            alignment.top -= canvas.minY
            alignment.bottom += canvas.maxY - reference.size.height
            let format = UIGraphicsImageRendererFormat.preferred()
            format.scale = resolution
            return UIGraphicsImageRenderer(size: canvas.size, format: format).image { _ in
                symbol.draw(in: drawing.offsetBy(dx: -canvas.minX, dy: -canvas.minY))
            }
            .withAlignmentRectInsets(alignment)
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
