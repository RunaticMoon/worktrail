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
            Text(MarkdownInline.attributed(headingText(line.source))).font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
        case .item(let status, let text):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                TaskStatusBadge(status: status)
                    .fixedSize()
                Text(MarkdownInline.attributed(displayText(text))).lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(status.koreanLabel), \(String(MarkdownInline.attributed(displayText(text)).characters))")
        case .text:
            markdownLine(displayText(line.source))
        case .blank:
            Color.clear.frame(height: 12).accessibilityHidden(true)
        }
    }

    /// Edited or AI-written lines may use Markdown headings, bullets or rules.
    @ViewBuilder private func markdownLine(_ source: String) -> some View {
        switch MarkdownDocumentParser.parse(source).first {
        case .some(let block) where !isParagraph(block): MarkdownBlockView(block: block)
        default: Text(MarkdownInline.attributed(source)).fixedSize(horizontal: false, vertical: true)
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
