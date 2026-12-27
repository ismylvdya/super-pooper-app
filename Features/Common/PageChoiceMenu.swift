import MenuEngineChumbulev
import SwiftUI

struct PageChoiceMenu<Value: Equatable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    var body: some View {
        MenuBubbleButton(selectionMode: .single, actions: {
            options.map { option in
                MenuAction(title: label(option), selection: { selection == option }, run: {
                    if selection != option { selection = option }
                })
            }
        }) {
            AlarmSoundValue(shown: label(selection))
        }
        .accessibilityIdentifier(title)
        .accessibilityLabel(Text(LocalizedStringKey(title)))
        .accessibilityValue(Text(verbatim: label(selection)))
    }
}
