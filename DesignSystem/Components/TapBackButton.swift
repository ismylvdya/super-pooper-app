import SwiftUI

extension View {
    func tapBackButton(isVisible: Bool = true) -> some View {
        modifier(TapBackButton(isVisible: isVisible))
    }
}

private struct TapBackButton: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let isVisible: Bool

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden()
            .background { BackSwipe(isAllowed: isVisible).frame(width: 0, height: 0) }
            .toolbar {
                if isVisible {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            dismiss()
                        } label: {
                            Label("common.back", systemImage: "chevron.backward")
                                .labelStyle(.iconOnly)
                        }
                        .highPriorityGesture(LongPressGesture().onEnded { _ in })
                    }
                }
            }
    }
}
