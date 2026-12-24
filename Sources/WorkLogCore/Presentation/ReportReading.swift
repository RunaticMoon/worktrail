import Foundation

/// 저장된 리포트 본문의 내부 ID를 화면에서 읽을 수 있는 내용으로 바꾸는 자료. 저장·복사 원문은 바꾸지 않는다.
public struct ReportReadingContext: Equatable, Sendable {
    public var sources: [String: FactSource] = [:]
    public var taskTitles: [String: String] = [:]
    public init() {}
    public init(facts: ReportFacts) {
        sources = Dictionary(facts.sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        taskTitles = Dictionary(facts.tasks.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
    }
}

/// 성과자료 목록 한 줄을 날짜·본문·상태·근거로 나눈다. 알 수 없는 형식은 본문에 원문 그대로 남긴다.
public struct ReportListLine: Equatable, Sendable {
    /// `[2026-10-10]`에서 읽은 업무일
    public var date: WorkDate?
    public var text: String
    /// `업무명 — 상태: 진행 → 완료; …`의 뒷부분. 있으면 text는 업무명이다.
    public var status: String?
    public var evidenceIDs: [String] = []

    public static func parse(_ source: String, context: ReportReadingContext = ReportReadingContext()) -> ReportListLine {
        var line = ReportListLine(text: source)
        let marker = " [근거: "
        if line.text.hasSuffix("]"), let start = line.text.range(of: marker, options: .backwards) {
            let ids = line.text[start.upperBound...].dropLast()
                .components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if ids.allSatisfy(isSourceID) {
                line.evidenceIDs = ids
                line.text = String(line.text[..<start.lowerBound])
            }
        }
        if line.text.hasPrefix("["), line.text.dropFirst(11).hasPrefix("] "),
           let date = WorkDate(String(line.text.dropFirst().prefix(10))) {
            line.date = date
            line.text = withoutBlockMarker(String(line.text.dropFirst(13)))
        } else if line.evidenceIDs.isEmpty, let range = line.text.range(of: " — 상태: ", options: .backwards) {
            line.status = withoutUnchangedArrow(String(line.text[range.upperBound...]))
            line.text = String(line.text[..<range.lowerBound])
        } else if let colon = line.text.range(of: ": "),
                  let title = context.taskTitles[String(line.text[..<colon.lowerBound])] {
            // ‘확인 필요’ 항목은 업무 ID로 저장되어 있다.
            line.text = title + ": " + line.text[colon.upperBound...]
        }
        return line
    }

    /// `진행 → 진행; …`처럼 기간 중 바뀌지 않은 상태는 한 번만 보여 준다.
    private static func withoutUnchangedArrow(_ status: String) -> String {
        let end = status.firstIndex(of: ";") ?? status.endIndex
        let states = status[..<end].components(separatedBy: " → ")
        return states.count == 2 && states[0] == states[1] ? states[0] + status[end...] : status
    }

    private static func isSourceID(_ id: String) -> Bool {
        ["activity:", "memo:", "supplement:", "report:"].contains { id.hasPrefix($0) && id.count > $0.count }
            && !id.contains(where: \.isWhitespace)
    }

    /// 메모 첫 줄이 제목·목록·인용이면 그 기호가 문장 가운데에 남는다.
    private static func withoutBlockMarker(_ text: String) -> String {
        switch MarkdownDocumentParser.parse(text).first {
        case .heading(_, let value), .listItem(_, let value, _), .quote(let value): return value.isEmpty ? text : value
        default: return text
        }
    }
}

public enum MarkdownEmphasis {
    /// CommonMark는 `**“강조”**는`처럼 문장부호 뒤에 한글 조사가 붙으면 굵게로 해석하지 않는다.
    /// 해석 후에도 남은 이런 쌍만 찾는다. 앞에서부터 겹치지 않는 (전체, 안쪽) 문자 범위.
    public static func unparsedStrong(in text: String) -> [(full: Range<Int>, inner: Range<Int>)] {
        let characters = Array(text)
        func isMark(_ index: Int) -> Bool {
            index + 1 < characters.count && characters[index] == "*" && characters[index + 1] == "*"
        }
        func isPunctuation(_ character: Character) -> Bool { character.isPunctuation || character.isSymbol }
        var result: [(Range<Int>, Range<Int>)] = []
        var open = 0
        while open < characters.count {
            guard isMark(open), open + 2 < characters.count, !characters[open + 2].isWhitespace, characters[open + 2] != "*" else {
                open += 1; continue
            }
            var close = open + 3
            while close < characters.count, characters[close] != "\n", !isMark(close) { close += 1 }
            guard isMark(close), !characters[close - 1].isWhitespace,
                  isPunctuation(characters[open + 2]) || isPunctuation(characters[close - 1]) else { open += 2; continue }
            result.append((open..<(close + 2), (open + 2)..<close))
            open = close + 2
        }
        return result
    }
}

public extension FactSourceKind {
    var koreanLabel: String {
        switch self {
        case .activity: return "진행 기록"
        case .memo: return "메모"
        case .supplement: return "보충 답변"
        case .report: return "이전 리포트"
        case .github: return "GitHub"
        case .jira: return "Jira"
        case .agent: return "AI 세션"
        }
    }
}
