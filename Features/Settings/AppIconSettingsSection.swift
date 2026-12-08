import SwiftUI
import UIKit

struct AppIconSettingsSection: View {
    @State private var selected = Choice.green
    @State private var isChanging = false
    @State private var showsError = false

    var body: some View {
        PlateSection(header: "settings.appIcon") {
            PlateRow(icon: nil, title: "settings.lightAppIcon") {
                Picker("settings.lightAppIcon", selection: Binding(get: { selected }, set: changeIcon)) {
                    ForEach(Choice.allCases, id: \.self) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityIdentifier("settings.lightAppIcon")
                .disabled(isChanging || !UIApplication.shared.supportsAlternateIcons)
            }
        }
        .onAppear { readSelection() }
        .alert("settings.appIcon.error", isPresented: $showsError) {
            Button("common.ok", role: .cancel) {}
        }
    }

    private func readSelection() {
        let current = UIApplication.shared.alternateIconName
        selected = Choice.allCases.first { $0.alternateIconName == current } ?? .green
    }

    private func changeIcon(_ choice: Choice) {
        guard choice != selected, !isChanging else { return }
        isChanging = true
        Task {
            defer {
                readSelection()
                isChanging = false
            }
            do {
                try await UIApplication.shared.setAlternateIconName(choice.alternateIconName)
            } catch {
                showsError = true
            }
        }
    }

    private enum Choice: CaseIterable {
        case green
        case white

        var alternateIconName: String? { self == .white ? "AppIconWhite" : nil }

        var label: LocalizedStringKey {
            switch self {
            case .green: "settings.appIcon.green"
            case .white: "settings.appIcon.white"
            }
        }
    }
}
