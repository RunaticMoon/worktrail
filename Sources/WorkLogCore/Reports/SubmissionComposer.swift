import Foundation

// 제출용 주간보고 결정적 분류·렌더링 (WEEK-01~04, P-01).
// ReportFacts만 입력으로 받는 순수 함수다. DB/AI/네트워크/Secret 접근 없음.
// 이 파일은 상세 성과 리포트(performance_report)와 무관하다.

private enum SubmissionGroupKey: Hashable {
    case project(String)
    case common
    case other
}

private struct SubmissionLine {
    var category: SubmissionCategory
    var text: String
    var taskIds: [String]
    var projectIds: [String]
    var planItemIds: [String]
    var evidenceIds: [String]
    var links: [FactLink]
    var subitems: [SubmissionSubitem]
    var groupKey: SubmissionGroupKey
    var order: Int
}

public enum SubmissionComposer {
    public static let commonHeading = "공통 업무"
    public static let otherHeading = "기타"

    /// 프로젝트별 적용 상태 표기 (perProject Task)
    private static let projectStatusWords: [TaskStatus: String] = [
        .completed: "적용 완료",
        .inProgress: "진행 중",
        .planned: "예정",
        .onHold: "보류",
        .cancelled: "취소",
    ]

    // MARK: - 지난주 기대 분류

    /// 지난주 Task의 기대 분류. completed / inProgress / nil(보고 제외 또는 reviewNotes 대상).
    public static func expectedPastCategory(for task: FactTask) -> SubmissionCategory? {
        switch task.statusAtCutoff {
        case .completed:
            return task.completionDatesInRange.isEmpty ? nil : .completed
        case .inProgress:
            return .inProgress
        case .planned:
            // 시작을 누르지 않았어도 지난주 진행 기록이나 기간 안에 완료한 체크리스트가 있으면 진행한 업무다.
            let hasCompletedChecklist = task.checklist.contains { $0.completedInRange }
            return task.activitySourceIds.isEmpty && !hasCompletedChecklist ? nil : .inProgress
        default:
            return nil
        }
    }

    /// 업무 줄로 이미 보고하는 이슈를 뺀 나머지. 보류·취소처럼 업무 줄이 없는 업무의 이슈는 남는다.
    static func unreportedIssues(_ facts: ReportFacts) -> [FactIssue] {
        var reported = Set(facts.tasks.filter { expectedPastCategory(for: $0) != nil }.map(\.id))
        for plan in facts.confirmedPlans where facts.task(plan.taskId) != nil {
            reported.insert(plan.taskId)
        }
        return (facts.issues ?? []).filter { reported.isDisjoint(with: $0.taskIds) }
    }

    // MARK: - 결정적 초안

    /// `excludedMemoCount`는 facts에서 미리 뺀, 업무에 연결하지 않은 메모 수. 빈 보고서의 이유를 알릴 때 쓴다.
    public static func compose(_ facts: ReportFacts, excludedMemoCount: Int = 0) -> SubmissionDraft {
        let sourceIds = facts.sourceIds
        let sourceById = Dictionary(facts.sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let issues = facts.issues ?? []
        let issueOwners = issueOwners(facts)
        var lines: [SubmissionLine] = []
        var reviewNotes: [String] = []
        var warnings: [String] = []

        // 2. 지난주 줄: facts.tasks 순서대로 expectedPastCategory != nil인 Task마다 1줄.
        for (index, task) in facts.tasks.enumerated() {
            guard let category = expectedPastCategory(for: task) else { continue }
            let linkedIssues = issues.filter { $0.taskIds.contains(task.id) }
            let ownedIssues = linkedIssues.filter { issueOwners[$0.id] == task.id }
            let parentIssues = ownedIssues.filter { sameTitle(task, $0) || $0.category == nil }
            let pendingIssues = ownedIssues.filter { !sameTitle(task, $0) && $0.category != nil }
            let sources = linkedSources(for: task, facts: facts, sourceById: sourceById)

            let parentLinks = orderedLinks(
                task.links + sources.flatMap(\.links) + parentIssues.flatMap(\.links))
            let parentLabels = parentIssues.map(\.label)
            var text = cleanedText(task.title, links: parentLinks, labels: parentLabels)
            if task.reopenedInRange {
                text += " (재개)"
            }
            if task.trackingMode == .perProject,
               task.projectIds.count >= 2,
               !task.projectStatuses.isEmpty {
                let notations = facts.projects.compactMap { project -> String? in
                    guard let status = task.projectStatuses[project.id],
                          let word = projectStatusWords[status] else { return nil }
                    return "\(project.name) \(word)"
                }
                if !notations.isEmpty {
                    text += " — " + notations.joined(separator: ", ")
                }
            }

            // 연결된 GitHub·Jira 이슈는 업무 줄의 근거로 합쳐 같은 일을 두 줄로 쓰지 않는다.
            let evidence = orderedUnion(task.activitySourceIds.filter { sourceIds.contains($0) }
                + linkedIssues.flatMap(\.evidenceIds))

            var subitems: [SubmissionSubitem] = []
            var remainingIssues = pendingIssues
            for item in task.checklist where item.completedInRange {
                let matching = remainingIssues.filter { issue($0, matchesChecklist: item) }
                if !matching.isEmpty {
                    let matchedIds = Set(matching.map(\.id))
                    remainingIssues.removeAll { matchedIds.contains($0.id) }
                }
                let subLinks = orderedLinks(item.links + matching.flatMap(\.links))
                let subLabels = matching.map(\.label)
                subitems.append(SubmissionSubitem(
                    category: .completed,
                    text: cleanedText(item.text, links: subLinks, labels: subLabels),
                    taskIds: [task.id],
                    planItemIds: [],
                    evidenceIds: orderedUnion(matching.flatMap(\.evidenceIds)),
                    links: subLinks))
            }
            for issue in remainingIssues {
                guard let issueCategory = issue.category else { continue }
                let links = orderedLinks(issue.links)
                subitems.append(SubmissionSubitem(
                    category: issueCategory,
                    text: cleanedText(issue.text, links: links, labels: [issue.label]),
                    taskIds: [task.id],
                    planItemIds: [],
                    evidenceIds: issue.evidenceIds,
                    links: links))
            }

            lines.append(SubmissionLine(
                category: category,
                text: text,
                taskIds: [task.id],
                projectIds: task.projectIds,
                planItemIds: [],
                evidenceIds: evidence,
                links: parentLinks,
                subitems: subitems,
                groupKey: groupKey(forProjectIds: task.projectIds, facts: facts),
                order: index
            ))
        }

        // 2-1. 업무 줄에 합쳐지지 않은 GitHub·Jira 이슈는 이슈마다 1줄. 업무를 만들거나 상태를 바꾸지 않는다.
        for (index, issue) in unreportedIssues(facts).enumerated() {
            guard let category = issue.category else { continue }
            let links = orderedLinks(issue.links)
            lines.append(SubmissionLine(
                category: category,
                text: cleanedText(issue.text, links: links, labels: [issue.label]),
                taskIds: [], projectIds: issue.projectIds, planItemIds: [],
                evidenceIds: issue.evidenceIds, links: links, subitems: [],
                groupKey: groupKey(forProjectIds: issue.projectIds, facts: facts),
                order: facts.tasks.count + index))
        }

        // 3. reviewNotes: 보류·취소는 세 표기 중 하나로 거짓 변환하지 않는다.
        for task in facts.tasks {
            switch task.statusAtCutoff {
            case .onHold: reviewNotes.append("보류: \(task.title)")
            case .cancelled: reviewNotes.append("취소: \(task.title)")
            // 업무 상태와 다른 분류로 넣거나 기록이 있는데 빠지는 업무는 이유를 알린다.
            case .planned where !task.activitySourceIds.isEmpty:
                reviewNotes.append("상태 확인: \(task.title) — 상태는 예정이지만 지난주 진행 기록이 있어 진행에 넣었습니다. 실제로 진행한 업무가 아니면 제외하세요.")
            case .completed where task.completionDatesInRange.isEmpty && !task.activitySourceIds.isEmpty:
                reviewNotes.append("상태 확인: \(task.title) — 지난주 진행 기록이 있지만 그 전에 완료한 업무라 실적에서 제외했습니다. 다시 진행했다면 재개일을 기록하세요.")
            default: break
            }
        }

        for issue in issues where issue.category == .completed {
            for task in facts.tasks where issue.taskIds.contains(task.id) && expectedPastCategory(for: task) == .inProgress {
                reviewNotes.append("상태 확인: \(task.title) — 연결된 \(issue.label)은 완료되었지만 업무 상태는 완료가 아닙니다. 끝난 업무라면 완료로 바꾸세요.")
            }
        }
        let undecided = unreportedIssues(facts).filter { $0.category == nil }
        if !undecided.isEmpty {
            let names = undecided.prefix(10).map { "\($0.text) — \($0.detail)" }.joined(separator: "; ")
            let rest = undecided.count > 10 ? " 외 \(undecided.count - 10)건" : ""
            reviewNotes.append("이슈 확인: 등록·리뷰·내용 변경만 있어 실적 줄에 넣지 않았습니다. \(names)\(rest)")
        }

        // 4. 예정 줄: confirmedPlans만 사용, 같은 taskId는 한 줄로 합친다.
        var planOrder: [String] = []
        var planGroups: [String: [FactPlanItem]] = [:]
        for plan in facts.confirmedPlans {
            // 이미 완료한 체크리스트 항목은 이번 주 예정이 아니다.
            if plan.scopeType == .checklistItem, let scopeId = plan.scopeId,
               let item = facts.task(plan.taskId)?.checklist.first(where: { $0.id == scopeId }),
               item.doneAtCutoff {
                continue
            }
            if planGroups[plan.taskId] == nil {
                planOrder.append(plan.taskId)
                planGroups[plan.taskId] = []
            }
            planGroups[plan.taskId]!.append(plan)
        }

        for (index, taskId) in planOrder.enumerated() {
            let plans = planGroups[taskId] ?? []
            let planItemIds = orderedUnion(plans.flatMap { $0.planItemIds })
            let explicitLabels = orderedUnion(plans.flatMap { $0.labels })

            if let task = facts.task(taskId) {
                let hasPastLine = expectedPastCategory(for: task) != nil
                let ownedIssues = hasPastLine ? [] : issues.filter {
                    $0.taskIds.contains(taskId) && issueOwners[$0.id] == taskId
                }
                let parentIssues = ownedIssues.filter { sameTitle(task, $0) || $0.category == nil }
                let pendingIssues = ownedIssues.filter { !sameTitle(task, $0) && $0.category != nil }
                let sources = hasPastLine ? [] : linkedSources(for: task, facts: facts, sourceById: sourceById)
                let parentLinks = orderedLinks(
                    task.links + sources.flatMap(\.links) + parentIssues.flatMap(\.links))
                let parentLabels = parentIssues.map(\.label)

                var subitems: [SubmissionSubitem] = []
                var plannedChecklistIds: [String] = []
                for plan in plans where plan.scopeType == .checklistItem {
                    if let scopeId = plan.scopeId, !plannedChecklistIds.contains(scopeId) {
                        plannedChecklistIds.append(scopeId)
                    }
                }
                for scopeId in plannedChecklistIds {
                    let itemPlans = plans.filter { $0.scopeType == .checklistItem && $0.scopeId == scopeId }
                    let ids = orderedUnion(itemPlans.flatMap(\.planItemIds))
                    guard let item = task.checklist.first(where: { $0.id == scopeId }) else {
                        let labels = orderedUnion(itemPlans.flatMap(\.labels))
                        guard !labels.isEmpty else { continue }
                        subitems.append(SubmissionSubitem(
                            category: .planned,
                            text: labels.joined(separator: ", "),
                            taskIds: [task.id],
                            planItemIds: ids,
                            evidenceIds: [],
                            links: []))
                        continue
                    }
                    guard !item.doneAtCutoff else { continue }
                    let links = orderedLinks(item.links)
                    subitems.append(SubmissionSubitem(
                        category: .planned,
                        text: cleanedText(item.text, links: links),
                        taskIds: [task.id],
                        planItemIds: ids,
                        evidenceIds: [],
                        links: links))
                }
                for issue in pendingIssues {
                    guard let issueCategory = issue.category else { continue }
                    let links = orderedLinks(issue.links)
                    subitems.append(SubmissionSubitem(
                        category: issueCategory,
                        text: cleanedText(issue.text, links: links, labels: [issue.label]),
                        taskIds: [task.id],
                        planItemIds: [],
                        evidenceIds: issue.evidenceIds,
                        links: links))
                }

                let nonChecklistPlans = plans.filter { $0.scopeType != .checklistItem }
                let nonChecklistLabels = orderedUnion(nonChecklistPlans.flatMap(\.labels))
                let rawLabels: [String]
                if !nonChecklistLabels.isEmpty {
                    rawLabels = nonChecklistLabels
                } else {
                    rawLabels = orderedUnion(nonChecklistPlans.flatMap {
                        scopeLabel(for: $0, task: task, facts: facts)
                    })
                }
                let planLabelLinks = FactLinkBuilder.links(urls: rawLabels.flatMap { LinkExtractor.urls(in: $0) })
                let allLinks = orderedLinks(parentLinks + planLabelLinks)
                let effectiveLabels = rawLabels.map {
                    cleanedText($0, links: allLinks, labels: parentLabels, keepOriginalWhenEmpty: false)
                }.filter { !$0.isEmpty }
                let title = cleanedText(task.title, links: allLinks, labels: parentLabels)
                let text = effectiveLabels.isEmpty
                    ? title
                    : title + " — " + effectiveLabels.joined(separator: ", ")
                let evidence = hasPastLine ? [] : orderedUnion(ownedIssues.flatMap(\.evidenceIds))
                lines.append(SubmissionLine(
                    category: .planned,
                    text: text,
                    taskIds: [task.id],
                    projectIds: task.projectIds,
                    planItemIds: planItemIds,
                    evidenceIds: evidence,
                    links: allLinks,
                    subitems: subitems,
                    groupKey: groupKey(forProjectIds: task.projectIds, facts: facts),
                    order: index
                ))
            } else {
                warnings.append("계획 업무 정보 없음: \(taskId)")
                guard !explicitLabels.isEmpty else { continue }
                lines.append(SubmissionLine(
                    category: .planned,
                    text: explicitLabels.joined(separator: ", "),
                    taskIds: [taskId],
                    projectIds: [],
                    planItemIds: planItemIds,
                    evidenceIds: [],
                    links: [],
                    subitems: [],
                    groupKey: .other,
                    order: index
                ))
            }
        }

        // 5-6. 그룹 구성·정렬.
        var grouped: [SubmissionGroupKey: [SubmissionLine]] = [:]
        for line in lines {
            grouped[line.groupKey, default: []].append(line)
        }

        var orderedKeys: [SubmissionGroupKey] = []
        for project in facts.projects {
            let key = SubmissionGroupKey.project(project.id)
            if grouped[key] != nil { orderedKeys.append(key) }
        }
        if grouped[.common] != nil { orderedKeys.append(.common) }
        if grouped[.other] != nil { orderedKeys.append(.other) }

        var groups: [SubmissionGroup] = []
        var counter = 0
        for key in orderedKeys {
            let sorted = (grouped[key] ?? []).sorted { lhs, rhs in
                let lr = categoryRank(lhs.category)
                let rr = categoryRank(rhs.category)
                if lr != rr { return lr < rr }
                return lhs.order < rhs.order
            }
            var items: [SubmissionItem] = []
            for line in sorted {
                counter += 1
                items.append(SubmissionItem(
                    itemId: "line-\(counter)",
                    category: line.category,
                    text: line.text,
                    taskIds: line.taskIds,
                    projectIds: line.projectIds,
                    planItemIds: line.planItemIds,
                    evidenceIds: line.evidenceIds,
                    links: line.links,
                    subitems: line.subitems
                ))
            }
            groups.append(SubmissionGroup(heading: heading(for: key, facts: facts), items: items))
        }

        if groups.isEmpty {
            warnings.append("이 기간에는 주간보고에 넣을 완료·진행 업무나 확정 계획이 없습니다. 보고 주와 업무 상태, 이번 주 계획 확정 여부를 확인하세요.")
            let linkedMemoIds = Set(facts.memoLinksAccepted.map { FactSource.memoId($0.memoId) })
            if excludedMemoCount > 0 || facts.sources.contains(where: { $0.kind == .memo && !linkedMemoIds.contains($0.id) }) {
                warnings.append("업무에 연결되지 않은 메모는 제출용 업무로 자동 변환하지 않습니다. 메모 내용을 보고하려면 업무를 만들거나 연결하고 상태·계획을 확인하세요.")
            }
        }

        return SubmissionDraft(groups: groups, reviewNotes: reviewNotes, warnings: warnings)
    }

    /// AI는 문장과 묶음만 다루므로 앱이 계산한 링크·세부작업 구조는 앱이 다시 붙인다.
    /// 세부작업 문장은 같은 순서·개수로 돌아온 것만 반영하고, 상태·근거·링크는 원래 값을 유지한다.
    static func restoringStructure(_ draft: SubmissionDraft, from seed: SubmissionDraft) -> SubmissionDraft {
        let seedById = Dictionary(seed.groups.flatMap(\.items).map { ($0.itemId, $0) },
                                  uniquingKeysWith: { first, _ in first })
        var result = draft
        result.groups = draft.groups.map { group in
            var copy = group
            copy.items = group.items.map { item in
                guard let original = seedById[item.itemId] else { return item }
                var restored = item
                restored.links = original.links
                if !item.subitems.isEmpty, item.subitems.count == original.subitems.count {
                    restored.subitems = zip(original.subitems, item.subitems).map { seedSubitem, aiSubitem in
                        var copy = seedSubitem
                        copy.text = aiSubitem.text
                        return copy
                    }
                } else {
                    restored.subitems = original.subitems
                }
                return restored
            }
            return copy
        }
        return result
    }

    // MARK: - 렌더링

    public static func render(_ draft: SubmissionDraft) -> String {
        var blocks: [String] = []
        for group in draft.groups {
            guard !group.items.isEmpty else { continue }
            var lines = [group.heading]
            for item in group.items {
                lines.append("\(item.category.koreanLabel) \(item.text)\(linkSuffix(item.links))")
                for subitem in item.subitems {
                    lines.append("  ㄴ \(subitem.category.koreanLabel) \(subitem.text)\(linkSuffix(subitem.links))")
                }
            }
            blocks.append(lines.joined(separator: "\n"))
        }
        return blocks.joined(separator: "\n\n")
    }

    // MARK: - 내부 헬퍼

    private static func categoryRank(_ category: SubmissionCategory) -> Int {
        switch category {
        case .completed: return 0
        case .inProgress: return 1
        case .planned: return 2
        }
    }

    private static func groupKey(forProjectIds projectIds: [String], facts: ReportFacts) -> SubmissionGroupKey {
        switch projectIds.count {
        case 0:
            return .other
        case 1:
            return facts.project(projectIds[0]).map { .project($0.id) } ?? .other
        default:
            return .common
        }
    }

    private static func heading(for key: SubmissionGroupKey, facts: ReportFacts) -> String {
        switch key {
        case .project(let id): return facts.project(id)?.name ?? otherHeading
        case .common: return commonHeading
        case .other: return otherHeading
        }
    }

    /// 배열 순서를 유지하며 중복을 제거한다.
    private static func orderedUnion(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values where !seen.contains(value) {
            seen.insert(value)
            result.append(value)
        }
        return result
    }

    private static func orderedLinks(_ links: [FactLink]) -> [FactLink] {
        var seen = Set<String>()
        var result: [FactLink] = []
        for link in links where !link.url.isEmpty && seen.insert(link.url).inserted {
            result.append(link)
        }
        return result
    }

    /// label이 비었을 때 scope에서 표시 문구를 유도한다.
    private static func scopeLabel(for plan: FactPlanItem, task: FactTask, facts: ReportFacts) -> [String] {
        switch plan.scopeType {
        case .taskProject:
            guard let scopeId = plan.scopeId,
                  let projectId = projectId(fromScopeId: scopeId),
                  let project = facts.project(projectId) else { return [] }
            return ["\(project.name) 적용"]
        case .checklistItem:
            guard let scopeId = plan.scopeId,
                  let item = task.checklist.first(where: { $0.id == scopeId }) else { return [] }
            return [item.text]
        case .wholeTask:
            return []
        }
    }

    /// "taskId/projectId"에서 projectId를 얻는다.
    private static func projectId(fromScopeId scopeId: String) -> String? {
        guard let separator = scopeId.firstIndex(of: "/") else { return nil }
        let projectId = scopeId[scopeId.index(after: separator)...]
        return projectId.isEmpty ? nil : String(projectId)
    }

    // MARK: - 이슈·링크·문장 정리

    /// 각 이슈를 어느 업무 줄에 붙일지 정한다. 지난주 업무 줄이 우선이고, 없으면 예정 업무 줄에 붙인다.
    private static func issueOwners(_ facts: ReportFacts) -> [String: String] {
        let pastIds = facts.tasks.filter { expectedPastCategory(for: $0) != nil }.map(\.id)
        let plannedIds = orderedUnion(facts.confirmedPlans.map(\.taskId)).filter { facts.task($0) != nil }
        var order: [String] = pastIds
        for id in plannedIds where !order.contains(id) { order.append(id) }
        var owners: [String: String] = [:]
        for issue in facts.issues ?? [] {
            if let taskId = order.first(where: { issue.taskIds.contains($0) }) {
                owners[issue.id] = taskId
            }
        }
        return owners
    }

    private static func linkedSources(for task: FactTask, facts: ReportFacts,
                                      sourceById: [String: FactSource]) -> [FactSource] {
        var ids = task.activitySourceIds.filter { sourceById[$0] != nil }
        let accepted = facts.memoLinksAccepted.filter { $0.taskId == task.id }
            .map { FactSource.memoId($0.memoId) }
        for id in accepted where sourceById[id] != nil && !ids.contains(id) { ids.append(id) }
        for source in facts.sources where source.taskId == task.id && !ids.contains(source.id) {
            ids.append(source.id)
        }
        return ids.compactMap { sourceById[$0] }
    }

    /// 상위 업무와 제목이 같은 이슈. 이슈 키·링크 중복 표기를 뺀 제목끼리 비교한다.
    private static func sameTitle(_ task: FactTask, _ issue: FactIssue) -> Bool {
        let rawTask = normalizeTitle(task.title)
        let rawIssue = normalizeTitle(issue.title)
        if !rawTask.isEmpty, rawTask == rawIssue { return true }
        let title = normalizeTitle(cleanedText(task.title, links: issue.links, labels: [issue.label]))
        let issueTitle = normalizeTitle(cleanedText(issue.title, links: issue.links, labels: [issue.label]))
        let issueText = normalizeTitle(cleanedText(issue.text, links: issue.links, labels: [issue.label]))
        guard !title.isEmpty else { return false }
        return title == issueTitle || title == issueText
    }

    private static func normalizeTitle(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// 체크리스트 항목에 같은 PR·이슈가 적혀 있는지 URL·이슈 이름·제목으로 확인한다.
    private static func issue(_ issue: FactIssue, matchesChecklist item: FactChecklistItem) -> Bool {
        let itemURLs = Set(item.links.map(\.url))
        if !itemURLs.isDisjoint(with: issue.links.map(\.url)) { return true }
        if mentions(issue.label, in: item.text) { return true }
        let title = normalizeTitle(issue.title)
        return !title.isEmpty && normalizeTitle(item.text).contains(title)
    }

    private static func mentions(_ label: String, in text: String) -> Bool {
        guard !label.isEmpty else { return false }
        let pattern = "(?i)(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: label) + "(?![0-9A-Za-z])"
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    /// 링크가 있으면 문장 속 URL·repo#번호·Jira 키 중복 표기를 빼고, 링크가 없으면 원문을 남긴다.
    static func cleanedText(_ text: String, links: [FactLink], labels: [String] = [],
                            keepOriginalWhenEmpty: Bool = true) -> String {
        guard !links.isEmpty else { return text }
        var result = text
        let uniqueLinks = orderedLinks(links)
        for url in uniqueLinks.map(\.url).sorted(by: { $0.count > $1.count }) {
            result = result.replacingOccurrences(of: url, with: "")
        }
        var tokens = Set(labels.filter { !$0.isEmpty })
        for link in uniqueLinks {
            if link.kind.lowercased() == "pr" || LinkType.classify(link.url) == .githubPullRequest {
                tokens.formUnion(pullRequestTokens(for: link.url))
            }
            if link.kind.lowercased() == "jira" || LinkType.classify(link.url) == .jiraIssue,
               let key = jiraKey(in: link.url) {
                tokens.insert(key)
            }
        }
        for token in tokens.sorted(by: { $0.count > $1.count }) {
            result = removingToken(token, from: result)
        }
        result = result.replacingOccurrences(of: #"\(\s*\)"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\[\s*\]"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s+([,.;:!?])"#, with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        let trimSet = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "-—–:：,，·"))
        result = result.trimmingCharacters(in: trimSet)
        if result.isEmpty { return keepOriginalWhenEmpty ? text : "" }
        return result
    }

    private static func removingToken(_ token: String, from text: String) -> String {
        let pattern = "(?i)(?<![A-Za-z0-9_])" + NSRegularExpression.escapedPattern(for: token)
            + "(?![A-Za-z0-9_])"
        return text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
    }

    /// GitHub PR URL에서 `repo#번호`, `owner/repo#번호` 표기를 만든다.
    private static func pullRequestTokens(for url: String) -> [String] {
        guard let range = url.range(of: "/pull/", options: .caseInsensitive) else { return [] }
        let digits = url[range.upperBound...].prefix(while: \.isNumber)
        guard !digits.isEmpty else { return [] }
        if let components = URLComponents(string: url) {
            let parts = components.path.split(separator: "/").map(String.init)
            if let pullIndex = parts.firstIndex(where: { $0.lowercased() == "pull" }), pullIndex >= 1 {
                let repo = parts[pullIndex - 1]
                var tokens = ["\(repo)#\(digits)"]
                if pullIndex >= 2 {
                    tokens.insert("\(parts[pullIndex - 2])/\(repo)#\(digits)", at: 0)
                }
                return tokens
            }
        }
        let before = String(url[..<range.lowerBound])
        var path = before
        if let scheme = before.range(of: "://") {
            let rest = before[scheme.upperBound...]
            path = rest.firstIndex(of: "/").map { String(rest[$0...]) } ?? ""
        }
        let parts = path.split(separator: "/").map(String.init)
        guard let repo = parts.last, !repo.isEmpty else { return [] }
        var tokens = ["\(repo)#\(digits)"]
        if parts.count >= 2 {
            tokens.insert("\(parts[parts.count - 2])/\(repo)#\(digits)", at: 0)
        }
        return tokens
    }

    private static func jiraKey(in url: String) -> String? {
        // query에 다른 이슈 키가 있어도 실제 이슈인 /browse/<KEY> 경로만 쓴다.
        guard let browse = url.range(of: "/browse/", options: .caseInsensitive) else { return nil }
        let rest = url[browse.upperBound...]
        let segment = rest.prefix { !"/?#".contains($0) }
        let pattern = #"^[A-Za-z][A-Za-z0-9_]+-[1-9][0-9]*"#
        guard let range = segment.range(of: pattern, options: .regularExpression) else { return nil }
        return String(segment[range])
    }

    // MARK: - 마크다운 링크

    private static func linkSuffix(_ links: [FactLink]) -> String {
        orderedLinks(links).map { link in
            let kind = link.kind.isEmpty ? FactLinkKind.name(for: link.url) : link.kind
            return " [\(escapeLinkLabel(kind))](\(markdownDestination(link.url)))"
        }.joined()
    }

    private static func escapeLinkLabel(_ text: String) -> String {
        var result = ""
        for character in text {
            if character == "\\" || character == "[" || character == "]" { result.append("\\") }
            result.append(character)
        }
        return result
    }

    /// 짝이 맞는 괄호는 CommonMark가 그대로 읽는다. 짝이 안 맞거나 공백·각괄호가 있으면 안전한 목적지로 감싼다.
    private static func markdownDestination(_ url: String) -> String {
        let hasAngleOrNewline = url.contains("<") || url.contains(">") || url.contains(where: \.isNewline)
        let hasWhitespace = url.contains(where: \.isWhitespace)
        if !hasAngleOrNewline && !hasWhitespace && parenthesesBalanced(url) {
            return url
        }
        if !hasAngleOrNewline {
            return "<\(url)>"
        }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "()<>")
        return url.addingPercentEncoding(withAllowedCharacters: allowed) ?? url
    }

    private static func parenthesesBalanced(_ url: String) -> Bool {
        var depth = 0
        for character in url {
            if character == "(" { depth += 1 }
            else if character == ")" {
                depth -= 1
                if depth < 0 { return false }
            }
        }
        return depth == 0
    }
}
