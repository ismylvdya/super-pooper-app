import SwiftUI

/// The list engine drives the native large-title collapse, as in List Lab.
struct EnginePageScaffold<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .ignoresSafeArea()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .roundedNavigationTitle(centered: true)
    }
}
