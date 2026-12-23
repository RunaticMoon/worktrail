#if os(macOS)
import SwiftUI
import WorkLogCore

/// Embed in the host's ScrollView so long documents share one scrolling surface.
@MainActor struct MarkdownDocumentView: View {
    let markdown: String
    private let identifier: String
    private let bodyLabel: String
    private let context: ReportReadingContext?
    private let calendar: WorkCalendar
    @StateObject private var document: ParsedDocumentState<[MarkdownDocumentBlock]>
    @State private var mode: DocumentDisplayMode = .preview

    init(markdown: String, accessibilityIdentifier: String? = nil,
         accessibilityLabel: String = "Markdown 본문, 읽기 전용",
         context: ReportReadingContext? = nil, calendar: WorkCalendar = WorkCalendar()) {
        self.markdown = markdown
        self.context = context
        self.calendar = calendar
        self.identifier = accessibilityIdentifier ?? "markdown-document"
        self.bodyLabel = accessibilityLabel
        // StateObject's autoclosure parses only when this view identity is first installed.
        self._document = StateObject(wrappedValue: ParsedDocumentState(
            source: markdown, parse: MarkdownDocumentParser.parse))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if markdown.isEmpty {
                Text("본문이 비어 있습니다.").foregroundStyle(WorkLogTheme.muted)
            } else if mode == .preview {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(document.value.indices, id: \.self) { index in
                        MarkdownBlockView(block: document.value[index], context: context, calendar: calendar)
                    }
                }
                .textSelection(.enabled)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(bodyLabel)
                .accessibilityValue(markdown)
                .accessibilityIdentifier("\(identifier)-preview")
            } else {
                Text(markdown)
                    .font(.system(size: 14, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(bodyLabel)
                    .accessibilityValue(markdown)
                    .accessibilityHint("Markdown 원문입니다. 텍스트를 선택하여 복사할 수 있습니다.")
                    .accessibilityIdentifier("\(identifier)-source")
            }
            DocumentModeToggle(mode: $mode, accessibilityIdentifier: "\(identifier)-mode",
                help: "미리보기는 서식을 표시하고, 텍스트는 Markdown 원문을 표시합니다.")
        }
        .font(.system(size: 14))
        .foregroundStyle(WorkLogTheme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier(identifier)
        .onChange(of: markdown, initial: true) { _, source in document.update(source) }
        .worklogSafeLinks()
    }
}

/// Keeps one parsed input per view identity, without retaining other reports globally.
@MainActor final class ParsedDocumentState<Value>: ObservableObject {
    @Published private(set) var value: Value
    private var source: String
    private let parse: (String) -> Value

    init(source: String, parse: @escaping (String) -> Value) {
        self.source = source
        self.parse = parse
        self.value = parse(source)
    }

    func update(_ source: String) {
        guard self.source != source else { return }
        self.source = source
        value = parse(source)
    }
}

/// Short Markdown such as a memo quoted as evidence; no display-mode switch of its own.
struct MarkdownExcerptView: View {
    let markdown: String
    var body: some View {
        let blocks = MarkdownDocumentParser.parse(markdown)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks.indices, id: \.self) { MarkdownBlockView(block: blocks[$0], isExcerpt: true) }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .worklogSafeLinks()
    }
}

extension View {
    /// Report and memo text may only open web and mail links.
    func worklogSafeLinks() -> some View {
        environment(\.openURL, OpenURLAction { url in
            ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
    }
}

struct MarkdownBlockView: View {
    let block: MarkdownDocumentBlock
    /// Present for performance reports: internal evidence and task IDs become readable controls.
    var context: ReportReadingContext? = nil
    var calendar: WorkCalendar = WorkCalendar()
    var isExcerpt = false

    @ViewBuilder var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(MarkdownInline.attributed(text))
                .font(isExcerpt ? .callout.weight(.semibold) : headingFont(level))
                .padding(.top, isExcerpt ? 0 : (level == 1 ? 8 : 12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(MarkdownInline.attributed(text)).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        case .listItem(let marker, let text, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker).monospacedDigit().foregroundStyle(WorkLogTheme.muted)
                if let context {
                    ReportListLineView(line: ReportListLine.parse(text, context: context), context: context,
                                       calendar: calendar)
                } else {
                    Text(MarkdownInline.attributed(text)).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.leading, CGFloat(min(depth, 4)) * 16)
            .fixedSize(horizontal: false, vertical: true)
        case .code(let language, let text):
            VStack(alignment: .leading, spacing: 8) {
                if !language.isEmpty {
                    Text(language).font(.caption).foregroundStyle(WorkLogTheme.muted)
                }
                ScrollView(.horizontal) {
                    Text(text).font(.system(size: 13, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: true)
                        .padding(.bottom, 4)
                }
                .accessibilityLabel(language.isEmpty ? "코드 블록" : "\(language) 코드 블록")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "text.quote").foregroundStyle(WorkLogTheme.muted).accessibilityHidden(true)
                Text(MarkdownInline.attributed(text)).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        case .table(let header, let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 8) {
                    GridRow {
                        ForEach(header.indices, id: \.self) { column in
                            tableCell(header[column]).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                        }
                    }
                    Divider()
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            ForEach(rows[row].indices, id: \.self) { tableCell(rows[row][$0]) }
                        }
                    }
                }.padding(12)
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("표")
        case .rule:
            Divider().padding(.vertical, 8)
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title2.weight(.bold)
        case 2: return .title3.weight(.semibold)
        default: return .headline
        }
    }

    /// Cells wrap at a readable width instead of stretching one long line across the table.
    private func tableCell(_ text: String) -> some View {
        Text(MarkdownInline.attributed(text))
            .frame(maxWidth: 320, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Inline Markdown shared by report bodies, weekly reports and evidence excerpts.
enum MarkdownInline {
    static func attributed(_ source: String) -> AttributedString {
        guard var text = try? AttributedString(markdown: source, options: .init(
            interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(source) }
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].font = .system(size: 14, design: .monospaced)
        }
        applyRemainingStrong(&text)
        linkBareURLs(&text)
        return text
    }

    private static func applyRemainingStrong(_ text: inout AttributedString) {
        for match in MarkdownEmphasis.unparsedStrong(in: String(text.characters)).reversed() {
            func range(_ offsets: Range<Int>) -> Range<AttributedString.Index> {
                text.index(text.startIndex, offsetByCharacters: offsets.lowerBound)
                    ..< text.index(text.startIndex, offsetByCharacters: offsets.upperBound)
            }
            let full = range(match.full)
            // Asterisks inside inline code are literal.
            guard !text[full].runs.contains(where: { $0.inlinePresentationIntent?.contains(.code) == true }) else { continue }
            var inner = AttributedString(text[range(match.inner)])
            for run in inner.runs {
                inner[run.range].inlinePresentationIntent = (run.inlinePresentationIntent ?? []).union(.stronglyEmphasized)
            }
            text.replaceSubrange(full, with: inner)
        }
    }

    private static func linkBareURLs(_ text: inout AttributedString) {
        let plain = String(text.characters)
        guard plain.contains("://"),
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let url = match.url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  let range = Range(match.range, in: plain), plain[range].contains("://") else { continue }
            let start = text.index(text.startIndex, offsetByCharacters: plain.distance(from: plain.startIndex, to: range.lowerBound))
            let end = text.index(start, offsetByCharacters: plain.distance(from: range.lowerBound, to: range.upperBound))
            guard text[start..<end].runs.allSatisfy({ $0.link == nil }) else { continue }
            text[start..<end].link = url
        }
    }
}
#endif
