import SwiftUI

/// What a hold of the page's title does (`searchOnTitleHold`).
struct TitleHoldAction {
    let run: () -> Void
}

extension EnvironmentValues {
    @Entry var titleHold: TitleHoldAction?
}
