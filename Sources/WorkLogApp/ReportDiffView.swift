#if os(macOS)
import SwiftUI
import WorkLogCore

struct ReportDiffView: View {
    let pendingDiff: [DiffLine]
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let added = pendingDiff.filter { $0.kind == .added }.count
        let removed = pendingDiff.filter { $0.kind == .removed }.count
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    headerTitle.fixedSize()
                    if added > 0 || removed > 0 { changeCount(added: added, removed: removed).fixedSize() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    headerTitle
                    if added > 0 || removed > 0 {
                        changeCount(added: added, removed: removed).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("+ 추가 · − 삭제 · = 유지").font(.callout).foregroundStyle(WorkLogTheme.muted)
            if pendingDiff.isEmpty {
                Text("비교할 본문이 없습니다.").foregroundStyle(WorkLogTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            else if !pendingDiff.contains(where: { $0.kind != .same }) {
                Label("본문 변경 없음", systemImage: "equal.circle")
            }
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(Array(pendingDiff.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 8) {
                        Text(marker(line.kind))
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(color(line.kind))
                            .frame(width: 18, alignment: .center)
                            .accessibilityHidden(true)
                        Text(line.text.isEmpty ? "(빈 줄)" : line.text).font(.body).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(rowBackground(line.kind), in: RoundedRectangle(cornerRadius: 4))
                    .overlay {
                        if contrast == .increased && line.kind != .same {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(WorkLogTheme.text, lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(label(line.kind)): \(line.text.isEmpty ? "빈 줄" : line.text)")
                }
            }
        }
    }

    private var headerTitle: some View {
        Text("변경 비교").font(.headline).accessibilityAddTraits(.isHeader)
    }

    private func changeCount(added: Int, removed: Int) -> some View {
        Text("추가 +\(added)줄 · 삭제 −\(removed)줄")
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(WorkLogTheme.muted)
            .accessibilityLabel("추가 \(added)줄, 삭제 \(removed)줄")
    }

    private func label(_ kind: DiffLine.Kind) -> String {
        switch kind { case .same: return "= 유지"; case .added: return "+ 추가"; case .removed: return "− 삭제" }
    }
    private func marker(_ kind: DiffLine.Kind) -> String {
        switch kind { case .same: return "="; case .added: return "+"; case .removed: return "−" }
    }
    private func color(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .same: return WorkLogTheme.muted
        case .added: return contrast == .increased ? WorkLogTheme.text : StatusTone.success.color
        case .removed: return contrast == .increased ? WorkLogTheme.text : StatusTone.danger.color
        }
    }
    private func rowBackground(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .same: return .clear
        case .added: return contrast == .increased ? .clear : StatusTone.success.color.opacity(0.08)
        case .removed: return contrast == .increased ? .clear : StatusTone.danger.color.opacity(0.08)
        }
    }
}
#endif
