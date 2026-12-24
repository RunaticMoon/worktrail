#if os(macOS)
import SwiftUI
import WorkLogCore

/// WEEK-02/03 reading surface. Unknown lines remain visible verbatim.
@MainActor struct SubmissionReportRichView: View {
    private let text: String
    @StateObject private var document: ParsedDocumentState<[SubmissionDocumentLine]>

    init(text: String) {
        self.text = text
        self._document = StateObject(wrappedValue: ParsedDocumentState(
            source: text, parse: SubmissionDocumentParser.parse))
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(document.value.indices, id: \.self) { index in
                lineView(document.value[index])
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(WorkLogTheme.text)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("submission-report-rich-body")
        .worklogSafeLinks()
        .onChange(of: text, initial: true) { _, source in document.update(source) }
    }

    @ViewBuilder private func lineView(_ line: SubmissionDocumentLine) -> some View {
        switch line.kind {
        case .heading:
            Text(submissionAttributed(headingText(line.source))).font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
        case .item(let status, let text):
            taskLine(status: status, text: displayText(text), indentation: 0)
        case .subitem(let status, let text):
            taskLine(status: status, text: displayText(text), indentation: 24)
        case .text:
            markdownLine(displayText(line.source))
        case .blank:
            Color.clear.frame(height: 12).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func taskLine(status: TaskStatus, text: String, indentation: CGFloat) -> some View {
        let attributed = submissionAttributed(text)
        let hasLinks = SubmissionInline.parse(text).contains {
            if case .link = $0 { return true }
            return false
        }
        let row = HStack(alignment: .firstTextBaseline, spacing: 10) {
            TaskStatusBadge(status: status)
                .fixedSize()
            Text(attributed).lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, indentation)
        if hasLinks {
            // Keep link runs addressable instead of collapsing the row into one element.
            row.accessibilityElement(children: .contain)
        } else {
            row.accessibilityElement(children: .ignore)
                .accessibilityLabel("\(status.koreanLabel), \(String(attributed.characters))")
        }
    }

    /// Kind names are links; non-http(s) markdown links stay literal and never become links.
    private func submissionAttributed(_ source: String) -> AttributedString {
        var result = AttributedString()
        for segment in SubmissionInline.parse(source) {
            switch segment {
            case .text(let text):
                result.append(MarkdownInline.attributed(text))
            case .literal(let text):
                result.append(AttributedString(text))
            case .link(let label, let url):
                var link = AttributedString(label)
                if let target = URL(string: url), SubmissionInline.isWebURL(url) {
                    link.link = target
                }
                result.append(link)
            }
        }
        for run in result.runs where run.link != nil {
            if let url = run.link, !SubmissionInline.isWebURL(url.absoluteString) {
                result[run.range].link = nil
            }
        }
        return result
    }

    /// Edited or AI-written lines may use Markdown headings, bullets or rules.
    @ViewBuilder private func markdownLine(_ source: String) -> some View {
        switch MarkdownDocumentParser.parse(source).first {
        case .some(let block) where !isParagraph(block): MarkdownBlockView(block: block)
        default: Text(submissionAttributed(source)).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func isParagraph(_ block: MarkdownDocumentBlock) -> Bool {
        switch block {
        case .paragraph, .code, .table: return true
        case .heading, .listItem, .quote, .rule: return false
        }
    }
    private func headingText(_ source: String) -> String {
        if case .heading(_, let text) = MarkdownDocumentParser.parse(displayText(source)).first { return text }
        return displayText(source)
    }

    // CRLF source stays exact for text mode and copying; only rendered lines omit CR.
    private func displayText(_ source: String) -> String {
        source.hasSuffix("\r") ? String(source.dropLast()) : source
    }
}
#endif
