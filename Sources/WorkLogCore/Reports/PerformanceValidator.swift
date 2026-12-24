import Foundation

/// AI가 만든 초안 또는 사용자가 편집한 성과 리포트 초안을 검사한다.
///
/// `PerformanceComposer.compose`가 만든 결정적 초안은 항상 `error`가 0이어야 한다.
/// 모든 메시지는 한국어이며, itemId가 있는 항목은 해당 아이템에 결부된다.
public enum PerformanceValidator {

    private static let allowedJobType = "performance_report"

    public static func hasErrors(_ findings: [ValidationFinding]) -> Bool {
        findings.contains { $0.severity == .error }
    }

    public static func validate(_ draft: PerformanceDraft, facts: ReportFacts) -> [ValidationFinding] {
        var findings: [ValidationFinding] = []

        // 1. 스키마
        if draft.schemaVersion != 1 {
            findings.append(.init(severity: .error, code: "schema",
                                  message: "schemaVersion이 1이 아닙니다."))
        }
        if draft.jobType != allowedJobType {
            findings.append(.init(severity: .error, code: "schema",
                                  message: "jobType이 \(allowedJobType)가 아닙니다."))
        }
        if draft.periodType != facts.periodType {
            findings.append(.init(severity: .error, code: "schema",
                                  message: "periodType이 입력 기간 유형(\(facts.periodType.rawValue))과 다릅니다."))
        }

        let validTaskIds = Set(facts.tasks.map(\.id))
        let validProjectIds = Set(facts.projects.map(\.id))
        let validEvidenceIds = facts.sourceIds
        let sourceById = Dictionary(facts.sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let knownURLs = Set(facts.sources.flatMap(\.sourceUrls))

        // 섹션 프로젝트 검증
        for section in draft.sections {
            for projectId in section.projectIds where !validProjectIds.contains(projectId) {
                findings.append(.init(severity: .error, code: "unknown_project",
                                      message: "입력에 없는 프로젝트입니다: \(projectId)"))
            }
        }

        var seenItemIds = Set<String>()
        var stateTaskCounts: [String: Int] = [:]
        var coveredTaskIds = Set<String>()

        for section in draft.sections {
            for item in section.items {
                let itemId = item.itemId

                if !seenItemIds.insert(itemId).inserted {
                    findings.append(.init(severity: .error, code: "duplicate_item_id",
                                          message: "itemId가 중복됩니다: \(itemId)", itemId: itemId))
                }

                if item.text.isEmpty {
                    findings.append(.init(severity: .error, code: "empty_text",
                                          message: "본문이 비어 있습니다.", itemId: itemId))
                } else if item.text.count > 1000 {
                    findings.append(.init(severity: .warning, code: "text_too_long",
                                          message: "본문이 1000자를 넘습니다.", itemId: itemId))
                }

                for taskId in item.taskIds {
                    if validTaskIds.contains(taskId) {
                        coveredTaskIds.insert(taskId)
                    } else {
                        findings.append(.init(severity: .error, code: "unknown_task",
                                              message: "입력에 없는 업무입니다: \(taskId)", itemId: itemId))
                    }
                }
                for projectId in item.projectIds where !validProjectIds.contains(projectId) {
                    findings.append(.init(severity: .error, code: "unknown_project",
                                          message: "입력에 없는 프로젝트입니다: \(projectId)", itemId: itemId))
                }
                for evidenceId in item.evidenceIds where !validEvidenceIds.contains(evidenceId) {
                    findings.append(.init(severity: .error, code: "unknown_evidence",
                                          message: "입력에 없는 근거입니다: \(evidenceId)", itemId: itemId))
                }

                // REP-T16: 기간 밖 근거
                for evidenceId in item.evidenceIds {
                    guard let source = sourceById[evidenceId] else { continue }
                    if source.kind == .supplement, let applies = source.applies {
                        if facts.range.intersection(applies) == nil {
                            findings.append(.init(severity: .error, code: "evidence_out_of_range",
                                                  message: "보충 답변의 대상 기간이 리포트 기간과 겹치지 않습니다: \(evidenceId)",
                                                  itemId: itemId))
                        }
                    } else if let workDate = source.workDate {
                        if !facts.range.contains(workDate) {
                            findings.append(.init(severity: .error, code: "evidence_out_of_range",
                                                  message: "근거의 업무일이 리포트 기간 밖입니다: \(evidenceId)",
                                                  itemId: itemId))
                        }
                    }
                }

                // REP-T10: 프로젝트 근거 불일치
                if item.kind == .activity && !item.evidenceIds.isEmpty {
                    for projectId in item.projectIds {
                        let satisfied = supports(projectId: projectId, item: item, facts: facts, sourceById: sourceById)
                        if !satisfied {
                            findings.append(.init(severity: .error, code: "project_evidence_mismatch",
                                                  message: "근거가 뒷받침하지 않는 프로젝트 기여입니다: \(projectId)",
                                                  itemId: itemId))
                        }
                    }
                }

                // 동일 Task state 중복
                if item.kind == .state {
                    for taskId in item.taskIds {
                        let count = (stateTaskCounts[taskId] ?? 0) + 1
                        stateTaskCounts[taskId] = count
                        if count >= 2 {
                            findings.append(.init(severity: .error, code: "duplicate_task_state",
                                                  message: "같은 업무의 상태가 여러 건으로 중복됩니다: \(taskId)",
                                                  itemId: itemId))
                        }
                    }
                }

                // REP-T09: 근거로 확인되지 않은 수치
                let citedTexts = item.evidenceIds.compactMap { sourceById[$0]?.text }.map(normalized)
                for token in uniqueMatches(numberPattern, in: facts.removingIssueLabels(from: item.text)) {
                    let needle = normalized(token)
                    if !citedTexts.contains(where: { $0.contains(needle) }) {
                        findings.append(.init(severity: .warning, code: "unverified_number",
                                              message: "근거에서 확인되지 않은 수치입니다(사용자 검토 필요): \(token)",
                                              itemId: itemId))
                    }
                }

                // 원문에 없는 URL
                for url in uniqueMatches(urlPattern, in: item.text) {
                    let cleaned = trimURLPunctuation(url)
                    if !knownURLs.contains(cleaned) {
                        findings.append(.init(severity: .error, code: "unknown_url",
                                              message: "입력 근거에 없는 URL입니다: \(cleaned)", itemId: itemId))
                    }
                }

                // 본문을 가져오지 않은 링크에 대한 주장
                let hasUnfetchedLink = item.evidenceIds
                    .compactMap { sourceById[$0] }
                    .contains { !$0.sourceUrls.isEmpty && !$0.urlBodyFetched }
                if hasUnfetchedLink {
                    let lower = item.text.lowercased()
                    let phrases = ["코드 변경을 확인", "diff", "pr 내용", "변경 내용을 검토", "링크 내용"]
                    if phrases.contains(where: { lower.contains($0) }) {
                        findings.append(.init(severity: .warning, code: "unfetched_link_claim",
                                              message: "본문을 가져오지 않은 링크의 내용을 주장하고 있습니다.",
                                              itemId: itemId))
                    }
                }

                // REP-T14: 취소·보류를 완료로 포장
                if item.kind == .state, let taskId = item.taskIds.first, let task = facts.task(taskId),
                   task.statusAtCutoff == .cancelled || task.statusAtCutoff == .onHold,
                   task.completionDatesInRange.isEmpty {
                    // 업무 제목에 들어 있는 "완료"·"보류" 같은 낱말은 상태 주장이 아니다.
                    let text = task.title.isEmpty ? item.text : item.text.replacingOccurrences(of: task.title, with: " ")
                    var probe = text.replacingOccurrences(of: "미완료", with: "")
                    probe = probe.replacingOccurrences(of: "적용 완료", with: "")
                    if probe.contains("완료") || Self.claimsCompletionInEnglish(text) {
                        // "보류되었고 목록 정리만 완료됨"처럼 실제 상태를 밝혔으면 차단하지 않고 검토만 요청한다.
                        let stated = Self.statesActualStatus(text, status: task.statusAtCutoff)
                        findings.append(.init(severity: stated ? .warning : .error, code: "status_misrepresented",
                                              message: stated
                                                  ? "취소·보류 업무에 완료 표현이 함께 있습니다(사용자 검토 필요): \(task.title)"
                                                  : "취소·보류 업무를 완료로 표현했습니다: \(taskId)",
                                              itemId: itemId))
                    }
                }
            }
        }

        for missing in draft.missingEvidence where !validTaskIds.contains(missing.taskId) {
            findings.append(.init(severity: .error, code: "unknown_task",
                                  message: "확인 필요 항목의 업무가 입력에 없습니다: \(missing.taskId)"))
        }

        // Task 커버리지
        for task in facts.tasks where !task.activitySourceIds.isEmpty {
            if !coveredTaskIds.contains(task.id) {
                findings.append(.init(severity: .warning, code: "missing_task_coverage",
                                      message: "활동 근거가 있는 업무가 리포트에 포함되지 않았습니다: \(task.id)"))
            }
        }

        return findings
    }

    /// 항목이 인용한 근거가 그 프로젝트의 기여를 뒷받침하는지(REP-T10).
    private static func supports(projectId: String, item: PerformanceItem, facts: ReportFacts,
                                 sourceById: [String: FactSource]) -> Bool {
        item.evidenceIds.compactMap { sourceById[$0] }.contains { source in
            if source.projectIds.contains(projectId) { return true }
            if source.projectIds.isEmpty, let taskId = source.taskId,
               facts.task(taskId)?.projectIds == [projectId] {
                return true
            }
            // 앱이 저장소·Jira 프로젝트 이름이나 업무로 확인한 이슈의 프로젝트
            if facts.issues?.contains(where: { $0.evidenceIds.contains(source.id) && $0.projectIds.contains(projectId)
                && ($0.taskIds.isEmpty || !Set($0.taskIds).isDisjoint(with: item.taskIds)) }) == true { return true }
            if source.projectIds.isEmpty, source.kind.isCollected {
                // Imported records retain memo identities. An explicit accepted link
                // supports only this item's task and that task's single project.
                return facts.memoLinksAccepted.contains { link in
                    source.id == FactSource.memoId(link.memoId)
                        && item.taskIds.contains(link.taskId)
                        && facts.task(link.taskId)?.projectIds == [projectId]
                }
            }
            return false
        }
    }

    /// AI 초안에서 사실을 바꾸지 않고 고칠 수 있는 표시만 정리한다.
    /// - 근거가 뒷받침하지 않는 프로젝트 연결은 뺀다(없는 기여를 만들지 않는 방향).
    /// - 겹치는 itemId는 새로 붙인다.
    /// - 어느 업무인지 알 수 없는 문장 앞에는 업무 제목을 붙인다.
    static func normalized(_ draft: PerformanceDraft, facts: ReportFacts) -> PerformanceDraft {
        let sourceById = Dictionary(facts.sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(facts.projects.map(\.id))
        var result = draft
        var removed = 0
        var used = Set<String>()
        for section in result.sections.indices {
            let heading = result.sections[section].heading
            for index in result.sections[section].items.indices {
                var item = result.sections[section].items[index]
                if item.kind == .activity, !item.evidenceIds.isEmpty {
                    // 입력에 없는 프로젝트 ID는 남겨 검증에서 오류로 잡는다.
                    let kept = item.projectIds.filter {
                        !known.contains($0) || supports(projectId: $0, item: item, facts: facts, sourceById: sourceById)
                    }
                    removed += item.projectIds.count - kept.count
                    item.projectIds = kept
                }
                if !used.insert(item.itemId).inserted {
                    var suffix = 2
                    while !used.insert("\(item.itemId)-\(suffix)").inserted { suffix += 1 }
                    item.itemId += "-\(suffix)"
                }
                if item.taskIds.count == 1, let title = facts.task(item.taskIds[0])?.title,
                   !item.text.isEmpty, !mentions(title, in: heading + " " + item.text) {
                    item.text = "\(title) — \(item.text)"
                }
                result.sections[section].items[index] = item
            }
        }
        // 이슈가 요약에서 빠지면 보고서에 반영되지 않은 것이다. 짧은 기간은 앱이 계산한 줄로 채운다.
        if facts.periodType == .daily || facts.periodType == .weekly {
            let cited = Set(result.sections.flatMap(\.items).flatMap(\.evidenceIds))
            let missing = (facts.issues ?? []).filter { cited.isDisjoint(with: $0.evidenceIds) }
            for issue in missing {
                var item = PerformanceComposer.issueItem(issue, facts: facts)
                var suffix = 1
                while !used.insert("issue-\(suffix)").inserted { suffix += 1 }
                item.itemId = "issue-\(suffix)"
                let section = result.sections.firstIndex { section in
                    section.items.contains { !Set($0.taskIds).isDisjoint(with: issue.taskIds) }
                        || (!issue.projectIds.isEmpty && section.projectIds == issue.projectIds)
                        || section.heading == PerformanceComposer.issueHeading
                }
                if let section { result.sections[section].items.append(item) }
                else {
                    result.sections.append(PerformanceSection(heading: PerformanceComposer.issueHeading,
                                                              projectIds: [], items: [item]))
                }
            }
        }
        if removed > 0 {
            result.warnings.append("근거로 확인되지 않은 프로젝트 연결 \(removed)건을 제외했습니다.")
        }
        return result
    }

    /// 제목이 그대로 있거나, 제목 낱말의 절반 이상이 있으면 그 업무를 말한 것으로 본다.
    private static func mentions(_ title: String, in text: String) -> Bool {
        let text = normalized(text).lowercased()
        if text.contains(normalized(title).lowercased()) { return true }
        let words = title.lowercased().split(whereSeparator: { $0.isWhitespace || $0.isPunctuation }).filter { $0.count >= 2 }
        guard !words.isEmpty else { return false }
        return words.filter { text.contains($0) }.count * 2 >= words.count
    }

    private static func statesActualStatus(_ text: String, status: TaskStatus?) -> Bool {
        let lower = text.lowercased()
        switch status {
        case .onHold: return ["보류", "on hold", "on-hold", "paused"].contains { lower.contains($0) }
        case .cancelled: return ["취소", "cancelled", "canceled"].contains { lower.contains($0) }
        default: return false
        }
    }

    // MARK: - 정규식 유틸

    /// 영어 출력의 단위도 검사한다. 영문 단위는 더 긴 단어의 앞부분과 겹치지 않게 뒤에 영문자가 없을 때만 맞춘다.
    /// "2026-08-17 원인", "3분기", "2 배포"처럼 날짜나 다른 낱말의 앞부분은 단위가 아니다.
    private static let numberPattern = "(?i)(?<![0-9]{4}-[0-9]{2}-)(?<![0-9])[0-9]+(\\.[0-9]+)?\\s*(%|퍼센트|시간|건|배(?![포치송])|분(?![기석])|초(?!안)|원(?![인문본칙격])|명(?![세칭])|(?:ms|percent|hours?|hrs?|minutes?|mins?|seconds?|secs?|times|cases?|people|won|krw)(?![a-z]))"

    /// 영어 완료 표현. 앞뒤가 영문자가 아니면 맞춘다("completed로 기록"처럼 한글 조사가 붙어도 잡고,
    /// "incomplete"·"abandoned" 같은 다른 단어의 일부는 제외한다).
    private static let englishCompletionPattern = "(?i)(?<![a-z])(?:completed?|done|finished)(?![a-z])"
    /// "not completed", "not yet fully done"처럼 not 뒤 두 단어 안에 오는 완료 표현은 부정이다.
    private static let englishNegatedCompletionPattern =
        "(?i)(?<![a-z])not(?:\\s+[a-z]+){0,2}\\s+(?:completed?|done|finished)(?![a-z])"

    /// 영어 문장에서 완료를 주장하는지. 부정된 완료 표현은 제외한다.
    static func claimsCompletionInEnglish(_ text: String) -> Bool {
        guard let negated = try? NSRegularExpression(pattern: englishNegatedCompletionPattern) else { return false }
        let probe = negated.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        return !uniqueMatches(englishCompletionPattern, in: probe).isEmpty
    }
    private static let urlPattern = "https?://[^\\s]+"

    private static func uniqueMatches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        var seen = Set<String>()
        var result: [String] = []
        for match in regex.matches(in: text, range: range) {
            let token = ns.substring(with: match.range)
            if seen.insert(token).inserted { result.append(token) }
        }
        return result
    }

    /// 공백을 무시한 비교용 정규화.
    private static func normalized(_ text: String) -> String {
        String(text.filter { !$0.isWhitespace })
    }

    private static func trimURLPunctuation(_ url: String) -> String {
        var result = url
        let trailing: Set<Character> = [")", "]", "}", ">", ",", ".", ";", ":", "!", "?", "\"", "'"]
        while let last = result.last, trailing.contains(last) { result.removeLast() }
        return result
    }
}
