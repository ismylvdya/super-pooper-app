import SwiftUI

struct ConflictDiffView: View {
    @Environment(\.tokens) private var tokens
    @Environment(\.displayScale) private var displayScale
    let comparison: ConflictComparison
    let calendar: Calendar
    let keep: (String) -> Void
    let startMerge: (String) -> Void
    @State private var expanded: Set<Int> = []

    var body: some View {
        GeometryReader { geometry in
            let width = max(tokens.space(.conflictColumnMinimum), geometry.size.width / 2)
            let totalWidth = width * CGFloat(comparison.versions.count)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    headers(width: width)
                    Divider()
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if comparison.diff.hasChanges {
                                ForEach(comparison.diff.blocks) { block in
                                    if block.isContext { contextButton(block) }
                                    if !block.isContext || expanded.contains(block.id) {
                                        ForEach(block.rows, id: \.self) { index in
                                            row(comparison.diff.rows[index], width: width)
                                        }
                                    }
                                }
                            } else {
                                Text(comparison.canResolve ? "conflicts.noChanges" : "conflicts.noReadableChanges")
                                    .secondaryText(.hint)
                                    .padding(tokens.space(.chipHorizontal))
                            }
                        }
                        .frame(width: totalWidth, alignment: .leading)
                        .padding(.bottom, tokens.space(.scrollEndRoom))
                    }
                }
                .frame(width: totalWidth, height: geometry.size.height)
            }
            .defaultScrollAnchor(.leading)
        }
    }

    private func headers(width: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(comparison.versions.indices, id: \.self) { index in
                let version = comparison.versions[index]
                HStack(alignment: .top, spacing: tokens.space(.chipGap)) {
                    VStack(alignment: .leading, spacing: tokens.space(.titleDetailGap)) {
                        Text(verbatim: title(version))
                            .font(.headline)
                            .lineLimit(2)
                        if let modified = version.modified {
                            Text(DateText.format(modified, Date.FormatStyle(date: .abbreviated, time: .standard), calendar: calendar))
                                .secondaryText(.hint)
                                .lineLimit(1)
                        }
                        if version.contents == .missing {
                            Text("conflicts.missingVersion").secondaryText(.hint)
                        } else if version.contents == .unavailable {
                            Text("conflicts.unavailableVersion").secondaryText(.hint)
                        } else if comparison.diff.differsAtEndOfFile, version.text?.last?.isNewline != true {
                            Text("conflicts.noFinalNewline").secondaryText(.hint)
                        }
                    }
                    Spacer(minLength: 0)
                    if let text = version.text, comparison.canResolve {
                        Menu {
                            Button("conflicts.keep") { keep(text) }
                                .accessibilityIdentifier("conflict.keep.\(index)")
                            Button("conflicts.merge.start") { startMerge(text) }
                        } label: {
                            Label("conflicts.versionActions", systemImage: "ellipsis.circle")
                                .labelStyle(.iconOnly)
                        }
                    }
                }
                .padding(tokens.space(.chipHorizontal))
                .frame(width: width, alignment: .topLeading)
                .overlay(alignment: .trailing) { columnDivider }
            }
        }
        .background(tokens.color(.plateBackground))
    }

    private func row(_ row: ConflictDiff.Row, width: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(row.lines.indices, id: \.self) { index in
                let line = row.lines[index]
                HStack(alignment: .firstTextBaseline, spacing: tokens.space(.chipGap)) {
                    Text(lineLabel(line))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(tint(line))
                        .fixedSize()
                        .accessibilityHidden(true)
                    Text(verbatim: line?.text ?? " ")
                        .font(.system(.callout, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityLabel(Text(accessibleLineLabel(line)))
                        .accessibilityHidden(line == nil)
                }
                .padding(.horizontal, tokens.space(.chipHorizontal))
                .padding(.vertical, tokens.space(.conflictDiffLineInset))
                .frame(width: width, alignment: .leading)
            }
        }
        .background {
            HStack(spacing: 0) {
                ForEach(row.lines.indices, id: \.self) { index in
                    let line = row.lines[index]
                    tint(line).opacity(line?.change == .context || line == nil ? 0 : tokens.ratio(.conflictDiffHighlight))
                        .frame(width: width)
                        .overlay(alignment: .trailing) { columnDivider }
                }
            }
        }
    }

    private func contextButton(_ block: ConflictDiff.Block) -> some View {
        Button {
            if expanded.remove(block.id) == nil { expanded.insert(block.id) }
        } label: {
            Label(L10n.format(expanded.contains(block.id) ? "conflicts.hideContext" : "conflicts.showContext", block.rows.count),
                  systemImage: expanded.contains(block.id) ? "chevron.up" : "ellipsis")
                .font(.caption)
                .padding(tokens.space(.chipHorizontal))
        }
        .buttonStyle(.plain)
        .foregroundStyle(tokens.color(.secondaryText))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tokens.color(.plateBackground))
    }

    private var columnDivider: some View {
        Rectangle()
            .fill(tokens.color(.listSeparator))
            .frame(width: 1 / displayScale)
            .allowsHitTesting(false)
    }

    private func title(_ version: NoteVersion) -> String {
        version.isCurrent ? L10n.string("conflicts.current") : L10n.format("conflicts.other", version.device ?? L10n.string("conflicts.unknownDevice"))
    }

    private func lineLabel(_ line: ConflictDiff.Line?) -> String {
        let digits = comparison.diff.lineNumberDigits
        guard let line else { return String(repeating: " ", count: digits + 2) }
        let prefix = switch line.change {
        case .context: " "
        case .added: "+"
        case .removed: "−"
        }
        let number = String(line.number)
        let padding = String(repeating: " ", count: max(0, digits - number.count))
        return "\(prefix) \(padding)\(number)"
    }

    private func accessibleLineLabel(_ line: ConflictDiff.Line?) -> String {
        guard let line else { return "" }
        let key = switch line.change {
        case .context: "conflicts.diff.context"
        case .added: "conflicts.diff.added"
        case .removed: "conflicts.diff.removed"
        }
        return L10n.format(key, line.number, line.text)
    }

    private func tint(_ line: ConflictDiff.Line?) -> Color {
        switch line?.change {
        case .added: tokens.color(.success)
        case .removed: tokens.color(.destructive)
        default: tokens.color(.secondaryText)
        }
    }
}
