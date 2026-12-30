import SwiftUI
import UIKit

struct HabitStepper<Label: View>: View {
    @Environment(\.tokens) private var tokens
    @Binding var value: Int
    let bounds: ClosedRange<Int>
    let label: () -> Label

    init(value: Binding<Int>, in bounds: ClosedRange<Int>, @ViewBuilder label: @escaping () -> Label) {
        _value = value
        self.bounds = bounds
        self.label = label
    }

    var body: some View {
        if ProcessInfo.processInfo.isiOSAppOnMac {
            // SwiftUI's Stepper can overflow the layout stack in an iPhone app running on Mac.
            HStack(spacing: tokens.space(.chipGap)) {
                label()
                MacHabitStepper(value: $value, bounds: bounds)
            }
        } else {
            Stepper(value: $value, in: bounds, label: label)
        }
    }
}

extension HabitStepper where Label == Text {
    init(_ title: String, value: Binding<Int>, in bounds: ClosedRange<Int>) {
        self.init(value: value, in: bounds) { Text(verbatim: title) }
    }
}

private struct MacHabitStepper: UIViewRepresentable {
    @Binding var value: Int
    let bounds: ClosedRange<Int>

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    func makeUIView(context: Context) -> UIStepper {
        let stepper = UIStepper()
        stepper.addTarget(context.coordinator, action: #selector(Coordinator.changeValue(_:)), for: .valueChanged)
        return stepper
    }

    func updateUIView(_ stepper: UIStepper, context: Context) {
        context.coordinator.value = $value
        stepper.minimumValue = Double(bounds.lowerBound)
        stepper.maximumValue = Double(bounds.upperBound)
        stepper.value = Double(value)
        stepper.isEnabled = context.environment.isEnabled
    }

    final class Coordinator: NSObject {
        var value: Binding<Int>

        init(value: Binding<Int>) { self.value = value }

        @objc func changeValue(_ sender: UIStepper) {
            if let next = Int(exactly: sender.value) { value.wrappedValue = next }
        }
    }
}
