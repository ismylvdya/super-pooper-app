import SwiftUI
import UIKit

/// The text of a note, a task's or a habit's, its draft's too: grows with the text, and a list goes on by itself
/// (`ListContinuation`, `rules.json` → `editing.listMarkers`). A `UITextView`, so the marker comes with the very
/// Return that asks for it: a SwiftUI field drops a text changed inside its own edit, and the marker could only follow later.
/// While typing, the text view is the source of the text: SwiftUI can hand back a value a keystroke old.
struct NoteTextField: View {
    @Environment(\.tokens) private var tokens
    @Environment(\.rules) private var rules
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.icons) private var icons
    @State private var isFocused = false
    @State private var input = NoteTextInput()
    @Binding var text: String
    let finish: () -> Void

    var body: some View {
        let textInset = tokens.space(.plateInner) - tokens.space(.descriptionButtonInset)
        let buttonSize = tokens.size(.descriptionButton)
        HStack(alignment: .bottom, spacing: textInset) {
            editor
                .padding(.leading, textInset)
                .padding(.trailing, isFocused ? 0 : textInset)
                .padding(.vertical, textInset)
                .frame(minHeight: buttonSize)
            if isFocused {
                Button {
                    guard input.view?.resignFirstResponder() == true else { return }
                    finish()
                } label: {
                    Image(systemName: icons[.markDone])
                        .resizable()
                        .scaledToFit()
                        .frame(width: buttonSize, height: buttonSize)
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(tokens.color(.systemBlue))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("taskPage.note.finish"))
            }
        }
    }

    private var editor: some View {
        NoteTextView(text: $text, font: tokens.uiFont(.rowTitle), color: tokens.uiColor(.primaryText),
                     markers: rules.editing.listMarkers, isEditable: isEnabled, isFocused: $isFocused, input: input)
            .accessibilityIdentifier("taskPage.note")
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("taskPage.note.placeholder")
                        .font(tokens.font(.rowTitle))
                        .foregroundStyle(tokens.color(.tertiaryText))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

private final class NoteTextInput {
    weak var view: UITextView?
}

private struct NoteTextView: UIViewRepresentable {
    @Binding var text: String
    let font: UIFont
    let color: UIColor
    let markers: [String]
    let isEditable: Bool
    @Binding var isFocused: Bool
    let input: NoteTextInput

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = isEditable
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.font = font
        view.textColor = color
        view.text = text
        input.view = view
        return view
    }

    /// Only what changed is set: assigning the font or the text again while typing would move the cursor.
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.font != font { view.font = font; view.invalidateIntrinsicContentSize() }
        if view.textColor != color { view.textColor = color }
        context.coordinator.updateEditability(of: view)
        if view.text != text, !view.isFirstResponder, view.markedTextRange == nil {
            view.text = text
            view.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        guard width > 0 else { return .zero }
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fitting.height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: NoteTextView
        private var editabilityUpdateQueued = false

        init(parent: NoteTextView) { self.parent = parent }

        func updateEditability(of view: UITextView) {
            guard view.isEditable != parent.isEditable, !editabilityUpdateQueued else { return }
            editabilityUpdateQueued = true
            // Disabling a focused UITextView asks SwiftUI to resolve the next responder synchronously.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self else { return }
                self.editabilityUpdateQueued = false
                guard let view, self.parent.input.view === view,
                      view.isEditable != self.parent.isEditable else { return }
                view.isEditable = self.parent.isEditable
            }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText typed: String) -> Bool {
            guard textView.markedTextRange == nil,
                  let edit = ListContinuation.edit(in: textView.text, replacing: range, with: typed, markers: parent.markers)
            else { return true }
            textView.text = edit.text
            textView.selectedRange = NSRange(location: edit.utf16Cursor, length: 0)
            changed(textView)
            return false
        }

        func textViewDidBeginEditing(_ textView: UITextView) { parent.isFocused = true }
        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.text != textView.text { parent.text = textView.text }
            if parent.isFocused { parent.isFocused = false }
        }

        func textViewDidChange(_ textView: UITextView) { changed(textView) }

        private func changed(_ textView: UITextView) {
            parent.text = textView.text
            textView.invalidateIntrinsicContentSize()
        }
    }
}
