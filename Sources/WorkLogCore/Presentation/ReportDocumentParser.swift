import Foundation

/// Display-only blocks. The original Markdown remains the editable/copyable source.
public enum MarkdownDocumentBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case listItem(marker: String, text: String, depth: Int)
    case code(language: String, text: String)
    case quote(String)
    case table(header: [String], rows: [[String]])
    case rule
}

public enum MarkdownDocumentParser {
    public static func parse(_ markdown: String) -> [MarkdownDocumentBlock] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownDocumentBlock] = []
        var paragraph: [String] = []
        var index = 0
        func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph.removeAll(keepingCapacity: true)
        }
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushParagraph()
            } else if let fence = fenceStart(trimmed) {
                flushParagraph()
                var code: [String] = []
                index += 1
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    let run = candidate.prefix(while: { $0 == fence.character })
                    if run.count >= fence.count && candidate.dropFirst(run.count).isEmpty { break }
                    code.append(lines[index])
                    index += 1
                }
                blocks.append(.code(language: fence.language, text: code.joined(separator: "\n")))
            } else if let heading = heading(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
            } else if index + 1 < lines.count, let columns = tableColumns(trimmed, delimiter: lines[index + 1]) {
                flushParagraph()
                var rows: [[String]] = []
                index += 2
                while index < lines.count, lines[index].contains("|"),
                      !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    let cells = tableCells(lines[index])
                    rows.append((0..<columns.count).map { $0 < cells.count ? cells[$0] : "" })
                    index += 1
                }
                blocks.append(.table(header: columns, rows: rows))
                continue
            } else if isRule(trimmed) {
                flushParagraph()
                blocks.append(.rule)
            } else if let item = listItem(line) {
                flushParagraph()
                blocks.append(.listItem(marker: item.marker, text: item.text, depth: item.depth))
            } else if trimmed.hasPrefix(">") {
                flushParagraph()
                var quote: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard candidate.hasPrefix(">") else { break }
                    var content = candidate.dropFirst()
                    if content.first == " " { content = content.dropFirst() }
                    quote.append(String(content))
                    index += 1
                }
                blocks.append(.quote(quote.joined(separator: "\n")))
                continue
            } else {
                paragraph.append(line)
            }
            index += 1
        }
        flushParagraph()
        return blocks
    }

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        let level = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        guard rest.first?.isWhitespace == true else { return nil }
        return (level, rest.trimmingCharacters(in: .whitespaces))
    }

    /// GFM 표: 머리글 줄 바로 아래에 열 수가 같은 `---` 구분 줄이 있을 때만 표로 본다.
    private static func tableColumns(_ line: String, delimiter: String) -> [String]? {
        guard line.contains("|"), delimiter.contains("|") else { return nil }
        let marks = tableCells(delimiter)
        guard marks.allSatisfy({ cell in
            let dashes = cell.drop { $0 == ":" }
            let core = dashes.last == ":" ? dashes.dropLast() : dashes
            return !core.isEmpty && core.allSatisfy { $0 == "-" }
        }) else { return nil }
        let header = tableCells(line)
        return header.count == marks.count ? header : nil
    }

    private static func tableCells(_ line: String) -> [String] {
        var cells: [String] = []
        var cell = ""
        var escaped = false
        for character in line.trimmingCharacters(in: .whitespaces) {
            if escaped {
                if character != "|" { cell.append("\\") }
                cell.append(character); escaped = false
            } else if character == "\\" { escaped = true }
            else if character == "|" { cells.append(cell); cell = "" }
            else { cell.append(character) }
        }
        if escaped { cell.append("\\") }
        cells.append(cell)
        if cells.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { cells.removeFirst() }
        if cells.count > 1, cells.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isRule(_ line: String) -> Bool {
        let marks = line.filter { !$0.isWhitespace }
        guard marks.count >= 3, let first = marks.first, "*-_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    private static func fenceStart(_ line: String) -> (character: Character, count: Int, language: String)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let count = line.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        return (first, count, line.dropFirst(count).trimmingCharacters(in: .whitespaces))
    }

    private static func listItem(_ line: String) -> (marker: String, text: String, depth: Int)? {
        let indent = line.prefix(while: { $0 == " " || $0 == "\t" })
        let depth = indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 2
        let content = line.dropFirst(indent.count)
        guard let first = content.first else { return nil }
        if "-*+".contains(first), content.dropFirst().first?.isWhitespace == true {
            let text = content.dropFirst().trimmingCharacters(in: .whitespaces)
            for (box, marker) in [("[ ] ", "☐"), ("[x] ", "☑"), ("[X] ", "☑")] where text.hasPrefix(box) {
                return (marker, text.dropFirst(box.count).trimmingCharacters(in: .whitespaces), depth)
            }
            return ("•", text, depth)
        }
        let digits = content.prefix(while: { $0.isASCII && $0.isNumber })
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        let remainder = content.dropFirst(digits.count)
        guard remainder.first == ".", remainder.dropFirst().first?.isWhitespace == true else { return nil }
        return (String(digits) + ".", remainder.dropFirst().trimmingCharacters(in: .whitespaces), depth)
    }
}

public enum SubmissionInlineSegment: Equatable, Sendable {
    case text(String)
    /// Markdown link syntax that is not an http/https link; render it without turning it into a link.
    case literal(String)
    case link(label: String, url: String)
}

/// Splits a submission line into visible text and clickable kind names.
/// Only http/https markdown links become links; malformed or other schemes stay literal.
public enum SubmissionInline {
    public static func parse(_ source: String) -> [SubmissionInlineSegment] {
        let characters = Array(source)
        var segments: [SubmissionInlineSegment] = []
        var text = ""
        func flushText() {
            guard !text.isEmpty else { return }
            segments.append(.text(text))
            text.removeAll(keepingCapacity: true)
        }
        var index = 0
        while index < characters.count {
            if characters[index] == "[",
               let candidate = linkCandidate(in: characters, at: index) {
                flushText()
                if isWebURL(candidate.url) {
                    segments.append(.link(label: candidate.label, url: candidate.url))
                } else {
                    segments.append(.literal(String(characters[index..<candidate.end])))
                }
                index = candidate.end
                continue
            }
            text.append(characters[index])
            index += 1
        }
        flushText()
        return segments
    }

    public static func isWebURL(_ url: String) -> Bool {
        guard !url.isEmpty, !url.contains(where: { $0.isWhitespace || $0.isNewline }) else { return false }
        if let components = URLComponents(string: url),
           let scheme = components.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           let host = components.host, !host.isEmpty {
            return true
        }
        // URLComponents can reject non-ASCII paths; fall back to the authority host.
        guard let separator = url.range(of: "://") else { return false }
        let scheme = url[..<separator.lowerBound].lowercased()
        guard scheme == "http" || scheme == "https" else { return false }
        let rest = url[separator.upperBound...]
        let authority = rest.prefix { !"/?#".contains($0) }
        let hostPort = authority.split(separator: "@").last ?? authority
        guard let host = hostPort.split(separator: ":").first, !host.isEmpty else { return false }
        return true
    }

    private struct LinkCandidate {
        let label: String
        let url: String
        let end: Int
    }

    private static func linkCandidate(in characters: [Character], at start: Int) -> LinkCandidate? {
        var index = start + 1
        var rawLabel: [Character] = []
        var closedLabel = false
        while index < characters.count {
            let character = characters[index]
            if character == "\\", index + 1 < characters.count {
                rawLabel.append(character)
                rawLabel.append(characters[index + 1])
                index += 2
                continue
            }
            if character == "]" {
                closedLabel = true
                break
            }
            if character.isNewline { return nil }
            rawLabel.append(character)
            index += 1
        }
        guard closedLabel, index + 1 < characters.count, characters[index + 1] == "(" else { return nil }
        let label = unescapeLabel(rawLabel)
        guard !label.isEmpty else { return nil }
        let destinationStart = index + 2
        guard destinationStart < characters.count else { return nil }
        var url = ""
        var end = destinationStart
        if characters[destinationStart] == "<" {
            var cursor = destinationStart + 1
            var destination: [Character] = []
            var closed = false
            while cursor < characters.count {
                let character = characters[cursor]
                if character == ">" {
                    closed = true
                    break
                }
                if character.isNewline { return nil }
                destination.append(character)
                cursor += 1
            }
            guard closed, cursor + 1 < characters.count, characters[cursor + 1] == ")" else { return nil }
            url = String(destination)
            end = cursor + 2
        } else {
            var depth = 1
            var destination: [Character] = []
            var cursor = destinationStart
            var closed = false
            while cursor < characters.count {
                let character = characters[cursor]
                if character == "\\", cursor + 1 < characters.count,
                   characters[cursor + 1] == "(" || characters[cursor + 1] == ")" {
                    destination.append(characters[cursor + 1])
                    cursor += 2
                    continue
                }
                if character == "(" {
                    depth += 1
                    destination.append(character)
                } else if character == ")" {
                    depth -= 1
                    if depth == 0 {
                        closed = true
                        break
                    }
                    destination.append(character)
                } else if character.isWhitespace || character.isNewline {
                    return nil
                } else {
                    destination.append(character)
                }
                cursor += 1
            }
            guard closed, !destination.isEmpty else { return nil }
            url = String(destination)
            end = cursor + 1
        }
        guard !url.isEmpty else { return nil }
        return LinkCandidate(label: label, url: url, end: end)
    }

    private static func unescapeLabel(_ characters: [Character]) -> String {
        var result = ""
        var index = 0
        while index < characters.count {
            if characters[index] == "\\", index + 1 < characters.count,
               "\\[]".contains(characters[index + 1]) {
                result.append(characters[index + 1])
                index += 2
            } else {
                result.append(characters[index])
                index += 1
            }
        }
        return result
    }
}

public struct SubmissionDocumentLine: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading
        case item(status: TaskStatus, text: String)
        case subitem(status: TaskStatus, text: String)
        case text
        case blank
    }
    public let source: String
    public let kind: Kind
}

/// Conservatively recognizes WEEK-02/03 without rewriting stored report text.
public enum SubmissionDocumentParser {
    public static func parse(_ text: String) -> [SubmissionDocumentLine] {
        // CRLF is one Swift Character; split at the LF byte to retain each original CR.
        let lines = text.utf8.split(separator: 10, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        var atGroupStart = true
        return lines.indices.map { index in
            let line = lines[index]
            let kind: SubmissionDocumentLine.Kind
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                kind = .blank
                atGroupStart = true
            } else if let item = item(line) {
                kind = .item(status: item.status, text: item.text)
                atGroupStart = false
            } else if let subitem = subitem(line) {
                kind = .subitem(status: subitem.status, text: subitem.text)
                atGroupStart = false
            } else {
                let nextIsItem = index + 1 < lines.count && item(lines[index + 1]) != nil
                kind = atGroupStart && nextIsItem ? .heading : .text
                atGroupStart = false
            }
            return SubmissionDocumentLine(source: line, kind: kind)
        }
    }

    /// HTML is supplemental; callers must also put the exact source on the plain-text pasteboard.
    public static func html(_ text: String) -> String {
        let body = parse(text).map { line -> String in
            switch line.kind {
            case .heading:
                return "<h3 style=\"margin:20px 0 8px;white-space:pre-wrap\">\(inlineHTML(line.source))</h3>"
            case .item(let status, _):
                // Escape the whole source and retain its spacing, including indentation.
                guard let range = line.source.range(of: status.koreanLabel) else {
                    return "<p>\(inlineHTML(line.source))</p>"
                }
                let before = inlineHTML(String(line.source[..<range.lowerBound]))
                let after = inlineHTML(String(line.source[range.upperBound...]))
                return "<p style=\"margin:4px 0;white-space:pre-wrap\">\(before)<strong>\(status.koreanLabel)</strong>\(after)</p>"
            case .subitem(let status, _):
                guard let range = line.source.range(of: status.koreanLabel) else {
                    return "<p style=\"margin:4px 0 4px 24px;white-space:pre-wrap\">\(inlineHTML(line.source))</p>"
                }
                let after = inlineHTML(String(line.source[range.upperBound...]))
                return "<p style=\"margin:4px 0 4px 24px;white-space:pre-wrap\"><strong>\(status.koreanLabel)</strong>\(after)</p>"
            case .text:
                return "<p style=\"margin:4px 0;white-space:pre-wrap\">\(inlineHTML(line.source))</p>"
            case .blank:
                return "<p style=\"margin:0\"><br></p>"
            }
        }.joined(separator: "\n")
        return "<!doctype html><html><head><meta charset=\"utf-8\"></head><body style=\"font-family:system-ui,sans-serif;font-size:14px\">\(body)</body></html>"
    }

    private static func inlineHTML(_ source: String) -> String {
        SubmissionInline.parse(source).map { segment -> String in
            switch segment {
            case .text(let text), .literal(let text):
                return escape(text)
            case .link(let label, let url):
                return "<a href=\"\(escape(url))\">\(escape(label))</a>"
            }
        }.joined()
    }

    private static func item(_ source: String) -> (status: TaskStatus, text: String)? {
        let line = source.trimmingCharacters(in: .whitespacesAndNewlines)
        for status in TaskStatus.allCases {
            let label = status.koreanLabel
            guard line.hasPrefix(label) else { continue }
            let rest = line.dropFirst(label.count)
            guard rest.first?.isWhitespace == true,
                  !rest.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            return (status, rest.trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    /// `  ㄴ 완료 ...` — indented subitem under the preceding task line.
    private static func subitem(_ source: String) -> (status: TaskStatus, text: String)? {
        let content = source.drop(while: { $0 == " " || $0 == "\t" })
        guard content.count < source.count, content.first == "ㄴ" else { return nil }
        let rest = content.dropFirst()
        guard rest.first?.isWhitespace == true else { return nil }
        return item(String(rest))
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
