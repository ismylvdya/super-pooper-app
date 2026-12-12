import SwiftUI
import UIKit

/// Changes the native back button's indicator while keeping UIKit's hit target and interactive pop.
struct BackButtonTint: UIViewControllerRepresentable {
    let background: UIColor?
    let diameter: CGFloat

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.background = background
        controller.diameter = diameter
        controller.apply()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.restore()
    }

    final class Controller: UIViewController {
        var background: UIColor?
        var diameter: CGFloat = 0
        private weak var item: UINavigationItem?
        private var saved: [(Appearance, UINavigationBarAppearance?)] = []
        private var appliedColor: UIColor?
        private var appliedDiameter: CGFloat = 0

        private typealias Appearance = ReferenceWritableKeyPath<UINavigationItem, UINavigationBarAppearance?>

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        func apply() {
            guard let background else { restore(); return }
            guard let navigationController else { return }
            var owner = parent
            while let candidate = owner, !navigationController.viewControllers.contains(candidate) { owner = candidate.parent }
            guard let destination = owner?.navigationItem else { return }
            if item === destination, background == appliedColor, diameter == appliedDiameter { return }

            let configuration = UIImage.SymbolConfiguration(pointSize: diameter, weight: .regular)
                .applying(UIImage.SymbolConfiguration(paletteColors: [.white, background]))
            guard let image = UIImage(systemName: "chevron.backward.circle.fill", withConfiguration: configuration)?
                .withRenderingMode(.alwaysOriginal) else { return }
            restore()
            item = destination
            appliedColor = background
            appliedDiameter = diameter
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
            appliedColor = nil
        }
    }
}
