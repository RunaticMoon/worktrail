#if os(macOS)
import AppKit
import SwiftUI
import WorkLogCore

/// Presentation uses stored source metadata; memo text never determines its source.
struct SourceActivityPresentation {
    let record: ImportedActivityRecord

    var sourceName: String { record.source.shortTitle }
    var symbol: String { Self.symbol(for: record.source) }

    static func symbol(for source: ActivitySource) -> String {
        switch source {
        case .github: return "arrow.triangle.branch"
        case .jira: return "ticket"
        case .agent: return "terminal"
        }
    }

    var headline: String {
        let display = record.display
        let repository = nonempty(display.repository) ?? "GitHub"
        let issue = nonempty(display.issueKey) ?? "Jira"
        switch display.kind {
        case .githubPush:
            let branch = nonempty(display.branch).map { " · \($0)" } ?? ""
            let count = display.commitCount.map { " · 커밋 \($0)개" } ?? ""
            return "\(repository)\(branch) push\(count)"
        case .githubPullRequest:
            return "\(repository) · \(pullRequestLabel) \(actionLabel(display.action, fallback: "활동"))"
        case .githubReview:
            return "\(repository) · \(pullRequestLabel) 리뷰 \(actionLabel(display.action, fallback: "등록"))"
        case .githubIssue:
            let number = display.number.map { "이슈 #\($0)" } ?? "이슈"
            return "\(repository) · \(number) \(actionLabel(display.action, fallback: "활동"))"
        case .agentSession:
            return nonempty(display.repository) ?? sourceName
        case .jiraCreated:
            return "\(issue) 생성"
        case .jiraTransition:
            let from = nonempty(display.statusFrom) ?? "이전 상태"
            let to = nonempty(display.statusTo) ?? "새 상태"
            return "\(issue) · \(from) → \(to)"
        case .jiraUpdated:
            return "\(issue) 업데이트"
        case .jiraWorklog:
            let duration = display.durationSeconds.map { " · \(durationLabel($0))" } ?? ""
            return "\(issue) 작업 시간 기록\(duration)"
        case .unknown:
            return nonempty(display.title) ?? firstLine ?? "\(sourceName) 수집 활동"
        }
    }

    var subtitle: String? {
        if let title = nonempty(record.display.title), title != headline { return title }
        if record.display.kind == .jiraUpdated, !record.display.changedFields.isEmpty {
            let fields = record.display.changedFields.prefix(3).joined(separator: ", ")
            let remainder = record.display.changedFields.count - 3
            return "변경: \(fields)" + (remainder > 0 ? " 외 \(remainder)개" : "")
        }
        return nil
    }

    var sourceURL: URL? {
        guard let parts = URLComponents(string: record.sourceURL),
              parts.scheme?.lowercased() == "https", parts.host?.isEmpty == false,
              parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }

    private var pullRequestLabel: String { record.display.number.map { "PR #\($0)" } ?? "PR" }
    private var firstLine: String? {
        guard let line = record.memo.body.split(whereSeparator: \.isNewline).first else { return nil }
        let prefix = "[\(record.source.title)] "
        let text = String(line)
        return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private func actionLabel(_ action: String?, fallback: String) -> String {
        guard let action = nonempty(action) else { return fallback }
        switch action.lowercased() {
        case "merged": return "병합됨"
        case "opened", "created": return "생성됨"
        case "closed": return "닫힘"
        case "reopened": return "다시 열림"
        case "edited", "updated", "synchronize": return "수정됨"
        case "submitted": return "등록됨"
        case "approved": return "승인됨"
        case "changes_requested": return "수정 요청"
        case "commented": return "의견 등록"
        case "dismissed": return "해제됨"
        default: return action.replacingOccurrences(of: "_", with: " ")
        }
    }

    private func durationLabel(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes >= 60 {
            let remainder = minutes % 60
            return "\(minutes / 60)시간" + (remainder > 0 ? " \(remainder)분" : "")
        }
        return minutes > 0 ? "\(minutes)분" : "\(max(0, seconds))초"
    }
}

@MainActor struct SourceActivityDetailView: View {
    let record: ImportedActivityRecord
    let calendar: WorkCalendar
    let onClose: () -> Void
    var onEdit: (() -> Void)? = nil
    @FocusState private var closeFocused: Bool

    private var presentation: SourceActivityPresentation { SourceActivityPresentation(record: record) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                headerInfo.frame(maxWidth: .infinity, alignment: .leading)
                closeButton
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actionControls }
                VStack(alignment: .leading, spacing: 8) { actionControls }
            }
            Divider()
            ScrollView {
                Text(record.memo.body).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("source-activity.body")
            }
        }
        .padding(WorkLogTheme.contentInset)
        .frame(minWidth: 540, minHeight: 440)
        .accessibilityIdentifier("source-activity.detail")
        .background(WorkLogKeyHandler { event in
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard modifiers == .command, event.keyCode == 13 else { return false }
            if !event.isARepeat { onClose() }
            return true
        })
        .background(SheetOutsideClickHandler(action: onClose))
        .onAppear { closeFocused = true }
    }

    private var headerInfo: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("\(presentation.sourceName) 활동", systemImage: presentation.symbol)
                .font(.headline)
            Text(presentation.headline)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let subtitle = presentation.subtitle {
                Text(subtitle)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            HStack(spacing: 6) {
                Text(record.occurredAt, style: .date)
                Text(record.occurredAt, style: .time)
            }
            .font(.callout).foregroundStyle(.secondary)
            .environment(\.calendar, calendar.calendar)
            .environment(\.timeZone, calendar.timeZone)
            .environment(\.locale, Locale(identifier: "ko_KR"))
        }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark").frame(width: 16, height: 16)
        }
            .buttonBorderShape(.circle)
            .accessibilityLabel("닫기")
            .accessibilityIdentifier("source-activity.close")
            .keyboardShortcut(.cancelAction)
            .focused($closeFocused)
            .worklogHelp("창 닫기", keys: "Esc")
    }

    @ViewBuilder private var actionControls: some View {
        if let url = presentation.sourceURL {
            Link(destination: url) { Label("\(presentation.sourceName)에서 원본 열기", systemImage: "arrow.up.right.square") }
                .accessibilityIdentifier("source-activity.original-link")
                .worklogHelp("브라우저에서 \(presentation.sourceName) 원본 열기")
        }
        if let onEdit {
            Button("기록 편집 · 업무 연결", action: onEdit)
                .accessibilityIdentifier("source-activity.edit")
                .worklogHelp("메모 본문 편집 및 보고서 근거 업무 연결")
        }
    }
}
#endif
