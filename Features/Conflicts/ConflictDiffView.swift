import SwiftUI

struct ConflictDiffView: View {
    @Environment(\.tokens) private var tokens
    @Environment(\.rules) private var rules
    @Environment(\.displayScale) private var displayScale
    let comparison: ConflictComparison
    let calendar: Calendar
    let keepVersion: (String) -> Void
    @State private var pager = TodayPager()

    private var pageCount: Int { max(1, comparison.versions.count - 1) }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width / 2
            let totalWidth = width * CGFloat(comparison.versions.count)
            let offset = CGFloat(pager.page) * width - pager.pageDrag
            let clampedOffset = min(max(offset, 0), CGFloat(pageCount - 1) * width)
            VStack(alignment: .leading, spacing: 0) {
                headers(width: width)
                Divider()
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if comparison.diff.hasChanges {
                            ForEach(comparison.diff.rows.indices, id: \.self) { index in
                                row(comparison.diff.rows[index], width: width)
                            }
                        } else {
                            Text(comparison.canResolve ? "conflicts.noChanges" : "conflicts.noReadableChanges")
                                .secondaryText(.hint)
                                .padding(tokens.space(.chipHorizontal))
                        }
                    }
                    .frame(width: totalWidth, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(width: totalWidth, height: geometry.size.height)
            .offset(x: -clampedOffset)
            .frame(width: geometry.size.width, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
            .background(pagePan(width: width))
        }
        .onChange(of: pageCount) { _, count in
            if pager.page >= count { pager.resetPage() }
        }
    }

    private func pagePan(width: CGFloat) -> TasksPagePan {
        TasksPagePan(axisRatio: rules.gestures.daySwipeAxisRatio, canBegin: {
            pageCount > 1 && width > 0
        }, onChange: { offset in
            guard offset != 0 || pager.isSwipingSideways else { return }
            pager.swipeChanged(CGSize(width: offset, height: 0), containerWidth: width,
                               pageCount: pageCount, gestures: rules.gestures)
        }, onEnd: { offset, projected, speed in
            pager.swipeEnded(CGSize(width: offset, height: 0), predicted: CGSize(width: projected, height: 0),
                             velocity: CGSize(width: speed, height: 0), containerWidth: width, pageCount: pageCount,
                             gestures: rules.gestures, duration: tokens.duration(.animation))
        }, onCancel: pager.endSwipe)
    }

    private func headers(width: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(comparison.versions.indices, id: \.self) { index in
                let version = comparison.versions[index]
                VStack(alignment: .leading, spacing: tokens.space(.titleDetailGap)) {
                    Text(verbatim: version.conflictTitle)
                        .font(.headline)
                        .lineLimit(2)
                    Button("conflicts.keep") {
                        if let text = version.text { keepVersion(text) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!comparison.canResolve || version.text == nil)
                    .accessibilityIdentifier("conflict.keep.\(index)")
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
                    tint(line).opacity(line == nil ? 0 : tokens.ratio(.conflictDiffHighlight))
                        .frame(width: width)
                        .overlay(alignment: .trailing) { columnDivider }
                }
            }
        }
    }

    private var columnDivider: some View {
        Rectangle()
            .fill(tokens.color(.listSeparator))
            .frame(width: 1 / displayScale)
            .allowsHitTesting(false)
    }

    private func lineLabel(_ line: ConflictDiff.Line?) -> String {
        let digits = comparison.diff.lineNumberDigits
        guard let line else { return String(repeating: " ", count: digits + 2) }
        let prefix = switch line.change {
        case .added: "+"
        case .modified: "~"
        }
        let number = String(line.number)
        let padding = String(repeating: " ", count: max(0, digits - number.count))
        return "\(prefix) \(padding)\(number)"
    }

    private func accessibleLineLabel(_ line: ConflictDiff.Line?) -> String {
        guard let line else { return "" }
        let key = switch line.change {
        case .added: "conflicts.diff.added"
        case .modified: "conflicts.diff.modified"
        }
        return L10n.format(key, line.number, line.text)
    }

    private func tint(_ line: ConflictDiff.Line?) -> Color {
        switch line?.change {
        case .added: tokens.color(.success)
        case .modified: tokens.color(.warning)
        default: tokens.color(.secondaryText)
        }
    }
}

extension NoteVersion {
    var conflictTitle: String {
        isCurrent ? L10n.string("conflicts.current") : L10n.format("conflicts.other", device ?? L10n.string("conflicts.unknownDevice"))
    }
}
