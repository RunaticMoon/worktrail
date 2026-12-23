#if os(macOS)
import SwiftUI
import WorkLogCore

/// One performance-report line: date, text and status separated, with evidence on demand.
struct ReportListLineView: View {
    let line: ReportListLine
    let context: ReportReadingContext
    let calendar: WorkCalendar

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(content)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if !line.evidenceIDs.isEmpty {
                ReportEvidenceButton(ids: line.evidenceIDs, context: context, calendar: calendar)
            }
        }
    }

    private var content: AttributedString {
        var text = MarkdownInline.attributed(line.text)
        if let status = line.status {
            text.font = .system(size: 14, weight: .semibold)
            var suffix = AttributedString("  " + status)
            suffix.foregroundColor = WorkLogTheme.muted
            text.append(suffix)
        }
        if let date = line.date {
            let label = KoreanDateLabel.monthDayWeekday(date, calendar: calendar, includeYear: false)
            var prefix = AttributedString("\(label)  ")
            prefix.foregroundColor = WorkLogTheme.muted
            text = prefix + text
        }
        return text
    }
}

private struct ReportEvidenceButton: View {
    let ids: [String]
    let context: ReportReadingContext
    let calendar: WorkCalendar
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Label(title, systemImage: "doc.text.magnifyingglass").font(.caption)
        }
        .buttonStyle(.borderless)
        .worklogHelp("이 문장의 근거 원문 보기")
        .accessibilityHint("이 문장의 근거 원문을 팝오버로 표시합니다")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            ScrollView {
                ReportEvidenceList(ids: ids, context: context, calendar: calendar).padding(16)
            }
            .frame(minWidth: 360, idealWidth: 460, maxWidth: 560,
                   minHeight: 240, idealHeight: 360, maxHeight: 480)
        }
    }

    private var title: String {
        if ids.count == 1, let source = context.sources[ids[0]] { return "근거 · \(source.kind.koreanLabel)" }
        return "근거 \(ids.count)개"
    }
}

struct ReportEvidenceList: View {
    let ids: [String]
    let context: ReportReadingContext
    let calendar: WorkCalendar

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(Array(ids.enumerated()), id: \.offset) { index, id in
                if index > 0 { Divider() }
                evidence(id)
            }
        }
    }

    @ViewBuilder private func evidence(_ id: String) -> some View {
        if let source = context.sources[id] {
            VStack(alignment: .leading, spacing: 6) {
                Text(heading(source)).font(.caption).foregroundStyle(WorkLogTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .help("\(id) · 원본 버전 \(source.revision)")
                if let title = source.taskId.flatMap({ context.taskTitles[$0] }) {
                    Text(title).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                }
                MarkdownExcerptView(markdown: source.text)
                ForEach(source.sourceUrls.filter { !source.text.contains($0) }, id: \.self) { link in
                    Text(MarkdownInline.attributed(link)).font(.callout).worklogSafeLinks()
                }
            }
        } else {
            Text("근거 원문을 찾을 수 없습니다 · \(id)").font(.callout).foregroundStyle(WorkLogTheme.muted)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func heading(_ source: FactSource) -> String {
        var parts = [source.kind.koreanLabel]
        if let applies = source.applies {
            parts.append(KoreanDateLabel.range(applies, calendar: calendar, includeYear: true))
        } else if let date = source.workDate {
            parts.append(KoreanDateLabel.monthDayWeekday(date, calendar: calendar, includeYear: true))
        }
        return parts.joined(separator: " · ")
    }
}
#endif
