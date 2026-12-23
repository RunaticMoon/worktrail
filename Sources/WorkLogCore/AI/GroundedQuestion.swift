import Foundation

/// 질문 문장에서 기록 검색에 쓸 단서를 뽑는다. 네트워크·AI 없이 결정적으로 동작한다.
/// "보류된 업무는 뭐가 있어?"처럼 원문에 그대로 없는 문장도 상태·기간·핵심 낱말로 기록을 찾게 한다.
struct GroundedQuestion: Equatable {
    /// 조사·어미와 "알려줘", "업무" 같은 일반 낱말을 뺀 핵심 낱말.
    var terms: [String]
    /// 질문이 가리키는 업무 상태.
    var statuses: Set<TaskStatus>
    /// "지난주", "9월" 같은 표현이 가리키는 기간.
    var range: DateRange?
    /// 마감·기한을 묻는 질문인지.
    var asksDueDate: Bool

    init(_ text: String, today: WorkDate, calendar: WorkCalendar) {
        var rest = text.lowercased()
        range = Self.takeRange(&rest, today: today, calendar: calendar)
        asksDueDate = rest.range(of: "마감|기한|데드라인|deadline|due", options: .regularExpression) != nil

        var statuses = Set<TaskStatus>()
        for (pattern, values) in Self.statusPatterns
        where rest.range(of: pattern, options: .regularExpression) != nil {
            statuses.formUnion(values)
        }
        self.statuses = statuses

        let words = rest.split(whereSeparator: { $0.isWhitespace || Self.separators.contains($0) })
            .map { String($0).trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        var terms: [String] = []
        for word in words {
            let stem = Self.stem(word)
            // "10월 8일에"에서 날짜를 빼고 남은 "에" 같은 조사도 낱말이 아니다.
            guard !Self.commonWords.contains(word), !Self.commonWords.contains(stem), !Self.suffixes.contains(word),
                  !terms.contains(stem) else { continue }
            terms.append(stem)
        }
        // "정리"처럼 일반 낱말만 입력했으면 입력 그대로 찾는다.
        if terms.isEmpty, statuses.isEmpty, range == nil, !asksDueDate {
            for word in words where !terms.contains(word) { terms.append(word) }
        }
        self.terms = Array(terms.prefix(12))
    }

    // MARK: - 상태

    private static let statusPatterns: [(String, Set<TaskStatus>)] = [
        ("보류|중단|멈춘|멈춰|on hold|paused", [.onHold]),
        ("완료|끝난|끝낸|끝냈|끝났|마친|마쳤|마무리|completed|finished", [.completed]),
        ("진행 ?중|진행하고|진행되고|진행하는|하고 ?있는|하는 ?중|in progress|ongoing", [.inProgress]),
        ("예정|계획|할 ?일|해야 ?(할|하|돼|되)|planned|to ?do", [.planned]),
        ("미완료|안 ?끝난|남은|남아|남았|remaining|unfinished", [.planned, .inProgress, .onHold]),
        ("취소|cancell?ed", [.cancelled]),
    ]

    // MARK: - 낱말

    private static let separators: Set<Character> = [",", "?", "!", "(", ")", "\"", "“", "”", "‘", "’", "…", ";"]

    /// 긴 것부터 비교한다. 검색이 부분 일치이므로 조금 더 잘라도 찾지 못하는 일은 없다.
    private static let suffixes: [String] = [
        "했었는지", "되었는지", "했는지", "됐는지", "하는지", "되는지", "인가요", "입니다", "했어요", "됐어요", "했나요", "됐나요",
        "이에요", "하기로", "하려는", "되었던", "에서는", "에서도", "으로는", "까지는", "까지만", "부터는", "이라는", "에게서", "한테서",
        "했던", "했어", "했나", "했지", "했고", "하는", "하던", "하면", "됐던", "됐어", "됐나", "되는", "해야", "인지", "인가", "예요",
        "에서", "에게", "한테", "까지", "부터", "으로", "처럼", "보다", "이랑", "하고", "이나", "라는", "마다", "밖에",
        "은", "는", "이", "가", "을", "를", "의", "에", "도", "로", "와", "과", "만", "랑", "된", "한", "할",
    ].sorted { $0.count > $1.count }

    static func stem(_ word: String) -> String {
        guard let last = word.unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value) else { return word }
        var result = word
        // 어미와 조사가 이어 붙는 "전환했는지는" 같은 경우까지 두 번만 벗긴다.
        for _ in 0..<2 {
            guard let suffix = suffixes.first(where: { result.hasSuffix($0) }),
                  result.count - suffix.count >= 2 else { break }
            result.removeLast(suffix.count)
        }
        return result
    }

    private static let commonWords: Set<String> = [
        "업무", "작업", "일", "일은", "일이", "일을", "일들", "기록", "내용", "것", "거", "게", "뭐", "뭐가", "뭐야", "뭘", "뭔가", "무엇",
        "무슨", "어디", "어디서", "어떤", "어떻게", "어떻", "어때", "언제", "왜", "누가", "누구", "몇", "얼마나", "얼마", "알려줘", "알려", "알려주세요",
        "정리", "정리해줘", "정리해", "정리해주세요", "요약", "요약해줘", "요약해", "보여줘", "보여", "찾아줘", "말해줘", "설명해줘", "설명",
        "있어", "있어요", "있나", "있나요", "있는", "있는지", "있었어", "있었", "있지", "없어", "했어", "했어요", "했나", "했지", "했는지", "했던", "한", "하는",
        "하고", "해", "해줘", "된", "됐어", "됐나", "되고", "진행", "상황", "상태", "현황", "현재", "지금", "아직", "관련", "관련된", "관련해서", "대해", "대해서", "대한",
        "좀", "그리고", "내가", "나", "나는", "제가", "우리", "모두", "전부", "전체", "목록", "리스트", "이유", "이유가", "이거", "그거", "중", "중인",
        "보류", "중단", "완료", "끝난", "끝낸", "마친", "마무리", "예정", "계획", "취소", "취소된", "할", "해야", "남은", "마감", "기한", "마감일",
        "what", "which", "when", "where", "who", "why", "how", "the", "a", "an", "is", "are", "was", "were", "did", "do", "does", "i", "my", "me", "we",
        "of", "in", "on", "to", "for", "and", "or", "with", "about", "any", "have", "has", "been", "task", "tasks", "work", "worked", "show", "list", "tell",
        "status", "completed", "finished", "planned", "due", "deadline", "hold", "progress", "cancelled", "canceled", "there", "that", "this", "it",
    ]

    // MARK: - 기간

    /// 기간 표현을 찾아 문장에서 빼고 구간으로 바꾼다. 처음 맞는 표현 하나만 쓴다.
    private static func takeRange(_ text: inout String, today: WorkDate, calendar: WorkCalendar) -> DateRange? {
        let monday = calendar.adding(days: 1 - calendar.isoWeekday(today), to: today)
        let month = WorkDate(year: today.year, month: today.month, day: 1)
        func days(_ offset: Int, _ count: Int = 1, from base: WorkDate) -> DateRange {
            let start = calendar.adding(days: offset, to: base)
            return DateRange(start: start, endExclusive: calendar.adding(days: count, to: start))
        }
        func months(_ start: WorkDate) -> DateRange {
            DateRange(start: start, endExclusive: calendar.adding(months: 1, to: start))
        }
        let fixed: [(String, DateRange)] = [
            ("(지지난|저저번) ?주", days(-14, 7, from: monday)),
            ("(지난|저번) ?주|last week", days(-7, 7, from: monday)),
            ("이번 ?주|금주|this week", days(0, 7, from: monday)),
            ("다음 ?주|차주|next week", days(7, 7, from: monday)),
            ("(지난|저번) ?달|전월|last month", months(calendar.adding(months: -1, to: month))),
            ("이번 ?달|당월|this month", months(month)),
            ("그저께|그제|엊그제", days(-2, from: today)),
            ("어제|어저께|yesterday", days(-1, from: today)),
            ("오늘|today", days(0, from: today)),
            ("내일|tomorrow", days(1, from: today)),
        ]
        for (pattern, range) in fixed {
            if let found = text.range(of: pattern, options: .regularExpression) {
                text.replaceSubrange(found, with: " ")
                return range
            }
        }
        if let numbers = take("(?:최근|지난) ?([0-9]{1,3}) ?일", from: &text), let count = Int(numbers[0]), count > 0 {
            return days(1 - count, count, from: today)
        }
        if let numbers = take("([0-9]{1,2})월 ?([0-9]{1,2})일", from: &text),
           let date = pastDate(month: numbers[0], day: numbers[1], today: today) {
            return days(0, from: date)
        }
        if let numbers = take("(?<![0-9])([0-9]{1,2})월", from: &text),
           let date = pastDate(month: numbers[0], day: "1", today: today) {
            return months(date)
        }
        if let found = text.range(of: "최근|요즘|요새|recently|lately", options: .regularExpression) {
            text.replaceSubrange(found, with: " ")
            return days(-29, 30, from: today)
        }
        return nil
    }

    /// 연도를 쓰지 않은 날짜는 오늘까지 가장 가까운 과거로 본다.
    private static func pastDate(month: String, day: String, today: WorkDate) -> WorkDate? {
        guard let month = Int(month), let day = Int(day) else { return nil }
        func date(_ year: Int) -> WorkDate? { WorkDate(String(format: "%04d-%02d-%02d", year, month, day)) }
        if let current = date(today.year), current <= today { return current }
        return date(today.year - 1)
    }

    private static func take(_ pattern: String, from text: inout String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let whole = Range(match.range, in: text) else { return nil }
        let groups = (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        text.replaceSubrange(whole, with: " ")
        return groups
    }
}
