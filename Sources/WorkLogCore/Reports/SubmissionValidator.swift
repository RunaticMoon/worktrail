import Foundation

// 제출용 주간보고 초안 검증 (P-01, REP-T15). AI가 만든 초안 또는 사용자가 편집한 초안을
// ReportFacts로 검사한다. DB/AI/네트워크/Secret 접근 없음.

public enum SubmissionValidator {
    public static func validate(_ draft: SubmissionDraft, facts: ReportFacts) -> [ValidationFinding] {
        var findings: [ValidationFinding] = []

        if draft.schemaVersion != 1 || draft.jobType != "submission_weekly" {
            findings.append(ValidationFinding(
                severity: .error,
                code: "schema",
                message: "초안 스키마가 올바르지 않습니다(schemaVersion=\(draft.schemaVersion), jobType=\(draft.jobType)).",
                itemId: nil
            ))
        }

        let knownTaskIds = Set(facts.tasks.map(\.id))
        let knownProjectIds = Set(facts.projects.map(\.id))
        let knownPlanItemIds = Set(facts.confirmedPlans.flatMap(\.planItemIds))
        let confirmedPlanTaskIds = Set(facts.confirmedPlans.map(\.taskId))
        let sourceIds = facts.sourceIds
        let knownURLs = knownURLs(for: facts)
        let sourceById = Dictionary(facts.sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let allItems = draft.groups.flatMap(\.items)

        var itemIdCounts: [String: Int] = [:]
        for item in allItems { itemIdCounts[item.itemId, default: 0] += 1 }

        for group in draft.groups {
            for item in group.items {
                let itemId: String? = item.itemId

                if item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    findings.append(ValidationFinding(
                        severity: .error, code: "empty_text", message: "빈 문장입니다.", itemId: itemId))
                } else if item.text.count > 200 {
                    findings.append(ValidationFinding(
                        severity: .warning, code: "text_too_long",
                        message: "문장이 너무 깁니다(\(item.text.count)자).", itemId: itemId))
                }

                if (itemIdCounts[item.itemId] ?? 0) > 1 {
                    findings.append(ValidationFinding(
                        severity: .error, code: "duplicate_item_id",
                        message: "itemId가 중복됩니다: \(item.itemId)", itemId: itemId))
                }

                if item.taskIds.isEmpty, let issue = facts.issue(citedBy: item.evidenceIds) {
                    // 업무 없이 수집한 GitHub·Jira 이슈 줄. 분류는 앱이 계산한 값이어야 한다.
                    if issue.category != item.category {
                        findings.append(ValidationFinding(
                            severity: .error, code: "category_mismatch",
                            message: "분류 불일치: \(issue.label)의 지난주 기준 분류는 \(issue.category?.koreanLabel ?? "없음")입니다.",
                            itemId: itemId))
                    }
                } else if item.taskIds.isEmpty {
                    findings.append(ValidationFinding(
                        severity: .error, code: "missing_task", message: "업무가 지정되지 않았습니다.", itemId: itemId))
                }
                for taskId in item.taskIds where !knownTaskIds.contains(taskId) {
                    findings.append(ValidationFinding(
                        severity: .error, code: "unknown_task",
                        message: "존재하지 않는 업무입니다: \(taskId)", itemId: itemId))
                }
                for projectId in item.projectIds where !knownProjectIds.contains(projectId) {
                    findings.append(ValidationFinding(
                        severity: .error, code: "unknown_project",
                        message: "존재하지 않는 프로젝트입니다: \(projectId)", itemId: itemId))
                }
                for planItemId in item.planItemIds where !knownPlanItemIds.contains(planItemId) {
                    findings.append(ValidationFinding(
                        severity: .error, code: "unknown_plan_item",
                        message: "존재하지 않는 계획 항목입니다: \(planItemId)", itemId: itemId))
                }
                for evidenceId in item.evidenceIds where !sourceIds.contains(evidenceId) {
                    findings.append(ValidationFinding(
                        severity: .error, code: "unknown_evidence",
                        message: "존재하지 않는 근거입니다: \(evidenceId)", itemId: itemId))
                }
                for link in item.links where !knownURLs.contains(link.url) {
                    findings.append(ValidationFinding(
                        severity: .error, code: "unknown_url",
                        message: "근거에 없는 URL입니다: \(link.url)", itemId: itemId))
                }
                for subitem in item.subitems {
                    if subitem.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        findings.append(ValidationFinding(
                            severity: .error, code: "empty_text", message: "빈 문장입니다.", itemId: itemId))
                    } else if subitem.text.count > 200 {
                        findings.append(ValidationFinding(
                            severity: .warning, code: "text_too_long",
                            message: "문장이 너무 깁니다(\(subitem.text.count)자).", itemId: itemId))
                    }
                    for taskId in subitem.taskIds where !knownTaskIds.contains(taskId) {
                        findings.append(ValidationFinding(
                            severity: .error, code: "unknown_task",
                            message: "존재하지 않는 업무입니다: \(taskId)", itemId: itemId))
                    }
                    for planItemId in subitem.planItemIds where !knownPlanItemIds.contains(planItemId) {
                        findings.append(ValidationFinding(
                            severity: .error, code: "unknown_plan_item",
                            message: "존재하지 않는 계획 항목입니다: \(planItemId)", itemId: itemId))
                    }
                    for evidenceId in subitem.evidenceIds where !sourceIds.contains(evidenceId) {
                        findings.append(ValidationFinding(
                            severity: .error, code: "unknown_evidence",
                            message: "존재하지 않는 근거입니다: \(evidenceId)", itemId: itemId))
                    }
                    for link in subitem.links where !knownURLs.contains(link.url) {
                        findings.append(ValidationFinding(
                            severity: .error, code: "unknown_url",
                            message: "근거에 없는 URL입니다: \(link.url)", itemId: itemId))
                    }
                    for url in extractURLs(from: subitem.text) where !knownURLs.contains(url) {
                        findings.append(ValidationFinding(
                            severity: .error, code: "unknown_url",
                            message: "근거에 없는 URL입니다: \(url)", itemId: itemId))
                    }
                    if subitem.category == .planned {
                        if subitem.planItemIds.isEmpty {
                            findings.append(ValidationFinding(
                                severity: .error, code: "unconfirmed_plan",
                                message: "확정되지 않은 계획입니다(계획 항목 없음).", itemId: itemId))
                        }
                        for taskId in subitem.taskIds where !confirmedPlanTaskIds.contains(taskId) {
                            findings.append(ValidationFinding(
                                severity: .error, code: "unconfirmed_plan",
                                message: "확정 계획에 없는 업무입니다: \(taskId)", itemId: itemId))
                        }
                    }
                }

                switch item.category {
                case .completed, .inProgress:
                    for taskId in item.taskIds {
                        guard let task = facts.task(taskId) else { continue }
                        let expected = SubmissionComposer.expectedPastCategory(for: task)
                        if expected != item.category {
                            let actual = task.statusAtCutoff?.koreanLabel ?? "기록 없음"
                            findings.append(ValidationFinding(
                                severity: .error, code: "category_mismatch",
                                message: "분류 불일치: '\(task.title)'의 지난주 기준 상태는 \(actual)입니다.",
                                itemId: itemId))
                        }
                    }
                case .planned:
                    if item.planItemIds.isEmpty {
                        findings.append(ValidationFinding(
                            severity: .error, code: "unconfirmed_plan",
                            message: "확정되지 않은 계획입니다(계획 항목 없음).", itemId: itemId))
                    }
                    for taskId in item.taskIds where !confirmedPlanTaskIds.contains(taskId) {
                        findings.append(ValidationFinding(
                            severity: .error, code: "unconfirmed_plan",
                            message: "확정 계획에 없는 업무입니다: \(taskId)", itemId: itemId))
                    }
                }

                for url in extractURLs(from: item.text) where !knownURLs.contains(url) {
                    findings.append(ValidationFinding(
                        severity: .error, code: "unknown_url",
                        message: "근거에 없는 URL입니다: \(url)", itemId: itemId))
                }

                // REP-T09(성과 리포트와 동일 규칙): 근거로 확인되지 않은 수치 → warning.
                let citedTexts = item.evidenceIds.compactMap { sourceById[$0]?.text }.map(normalized)
                for token in uniqueMatches(numberPattern, in: facts.removingIssueLabels(from: item.text)) {
                    let needle = normalized(token)
                    if !citedTexts.contains(where: { $0.contains(needle) }) {
                        findings.append(ValidationFinding(
                            severity: .warning, code: "unverified_number",
                            message: "근거에서 확인되지 않은 수치입니다(사용자 검토 필요): \(token)",
                            itemId: itemId))
                    }
                }

                // 본문을 가져오지 않은 링크의 내용을 주장 → warning.
                let hasUnfetchedLink = item.evidenceIds
                    .compactMap { sourceById[$0] }
                    .contains { !$0.sourceUrls.isEmpty && !$0.urlBodyFetched }
                if hasUnfetchedLink {
                    let lower = item.text.lowercased()
                    let phrases = ["코드 변경을 확인", "diff", "pr 내용", "변경 내용을 검토", "링크 내용"]
                    if phrases.contains(where: { lower.contains($0) }) {
                        findings.append(ValidationFinding(
                            severity: .warning, code: "unfetched_link_claim",
                            message: "본문을 가져오지 않은 링크의 내용을 주장하고 있습니다.",
                            itemId: itemId))
                    }
                }
            }
        }

        // 같은 category 안에서 같은 taskId가 2개 이상 item에 나오면 중복.
        for category in SubmissionCategory.allCases {
            var counts: [String: Int] = [:]
            for item in allItems where item.category == category {
                for taskId in item.taskIds { counts[taskId, default: 0] += 1 }
            }
            for item in allItems where item.category == category {
                for taskId in item.taskIds where (counts[taskId] ?? 0) > 1 {
                    findings.append(ValidationFinding(
                        severity: .error, code: "duplicate_in_category",
                        message: "같은 \(category.koreanLabel) 구분에서 업무가 중복됩니다: \(taskId)",
                        itemId: item.itemId))
                }
            }
        }

        // 보고 대상 Task가 초안에서 빠짐(사용자가 제외했을 수 있으므로 warning).
        for task in facts.tasks {
            guard let expected = SubmissionComposer.expectedPastCategory(for: task) else { continue }
            let present = allItems.contains { $0.category == expected && $0.taskIds.contains(task.id) }
            if !present {
                findings.append(ValidationFinding(
                    severity: .warning, code: "missing_reportable",
                    message: "지난주 보고 대상 업무가 초안에 없습니다: \(task.title)", itemId: nil))
            }
        }

        let allEvidenceIds = Set(allItems.flatMap { item in
            item.evidenceIds + item.subitems.flatMap(\.evidenceIds)
        })
        for issue in SubmissionComposer.unreportedIssues(facts) where issue.category != nil {
            if allEvidenceIds.isDisjoint(with: issue.evidenceIds) {
                findings.append(ValidationFinding(
                    severity: .warning, code: "missing_reportable",
                    message: "지난주 GitHub·Jira 이슈가 초안에 없습니다: \(issue.text)", itemId: nil))
            }
        }

        return findings
    }

    public static func hasErrors(_ findings: [ValidationFinding]) -> Bool {
        findings.contains { $0.severity == .error }
    }

    /// 초안 문구와 링크·근거에서 허용되는 URL 집합. 초안 문구는 업무 제목·체크리스트·계획 문구에서
    /// 나오므로 거기 적힌 URL도 입력에 있는 URL이다.
    static func knownURLs(for facts: ReportFacts) -> Set<String> {
        let factTexts = facts.tasks.flatMap { [$0.title] + $0.checklist.map(\.text) }
            + facts.confirmedPlans.flatMap(\.labels)
            + (facts.issues ?? []).flatMap { [$0.title, $0.text] }
        let factLinks = facts.tasks.flatMap { $0.links + $0.checklist.flatMap(\.links) }
            + facts.sources.flatMap(\.links)
            + (facts.issues ?? []).flatMap(\.links)
        return Set(facts.sources.flatMap(\.sourceUrls)
            + factLinks.map(\.url) + factTexts.flatMap(extractURLs(from:)))
    }

    // MARK: - URL 추출

    private static let urlRegex = try? NSRegularExpression(pattern: "https?://[^\\s]+")
    private static let trailingPunctuation = ".,;:!?)]}>\"'、。·"
    private static let matchingOpener: [Character: Character] = [")": "(", "]": "[", "}": "{"]

    static func extractURLs(from text: String) -> [String] {
        guard let regex = urlRegex else { return [] }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var urls: [String] = []
        for match in matches {
            var url = ns.substring(with: match.range)
            while let last = url.last, trailingPunctuation.contains(last) {
                if let opener = matchingOpener[last],
                   url.filter({ $0 == last }).count <= url.filter({ $0 == opener }).count {
                    break
                }
                url.removeLast()
            }
            if !url.isEmpty { urls.append(url) }
        }
        return urls
    }

    // MARK: - 수치·링크 검사 유틸 (PerformanceValidator와 같은 규칙·정규식)

    /// 수치 표현: 숫자 + 단위.
    private static let numberPattern = "(?<![0-9]{4}-[0-9]{2}-)(?<![0-9])[0-9]+(\\.[0-9]+)?\\s*(%|퍼센트|시간|건|배(?![포치송])|분(?![기석])|초(?!안)|원(?![인문본칙격])|명(?![세칭])|ms)"

    /// 패턴 매치를 중복 없이 등장 순서대로 반환한다.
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
}
