import SwiftUI

/// The rounded group background.
struct Plate<Content: View>: View {
    @Environment(\.tokens) private var tokens
    var inset: SpacingToken = .plateInner
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: tokens.space(.plateRowGap)) { content }
            .padding(tokens.space(inset))
            .frame(maxWidth: .infinity, alignment: .leading)
            .plate(.group)
    }
}
