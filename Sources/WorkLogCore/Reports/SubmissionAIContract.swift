import Foundation

/// AI가 반환하는 제출용 주간보고 응답.
/// 링크와 세부작업의 분류·근거·구조는 앱이 소유하므로 이 계약에서는 문장과 묶음 제안만 받는다.
struct SubmissionAIOutput: Codable, Hashable, Sendable {
    var schemaVersion: Int
    var jobType: String
    var groups: [SubmissionAIGroup]
    var reviewNotes: [String]
    var warnings: [String]
    var groupings: [SubmissionAIGrouping]

    init(schemaVersion: Int = 1, jobType: String = "submission_weekly",
         groups: [SubmissionAIGroup], reviewNotes: [String] = [], warnings: [String] = [],
         groupings: [SubmissionAIGrouping] = []) {
        self.schemaVersion = schemaVersion
        self.jobType = jobType
        self.groups = groups
        self.reviewNotes = reviewNotes
        self.warnings = warnings
        self.groupings = groupings
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, jobType, groups, reviewNotes, warnings, groupings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        jobType = try c.decode(String.self, forKey: .jobType)
        groups = try c.decode([SubmissionAIGroup].self, forKey: .groups)
        reviewNotes = try c.decode([String].self, forKey: .reviewNotes)
        warnings = try c.decode([String].self, forKey: .warnings)
        groupings = try c.decodeIfPresent([SubmissionAIGrouping].self, forKey: .groupings) ?? []
    }
}

struct SubmissionAIGroup: Codable, Hashable, Sendable {
    var heading: String
    var items: [SubmissionAIItem]

    init(heading: String, items: [SubmissionAIItem]) {
        self.heading = heading
        self.items = items
    }
}

struct SubmissionAIItem: Codable, Hashable, Sendable {
    var itemId: String
    var category: SubmissionCategory
    var text: String
    var taskIds: [String]
    var projectIds: [String]
    var planItemIds: [String]
    var evidenceIds: [String]
    /// 앱 소유 링크. AI가 변경할 수 없으며, 응답에 잘못된 URL이 있으면 검증에서 거부한다.
    var links: [FactLink]?
    /// 기존 세부작업의 문장을 같은 순서로 다듬어 돌려준다.
    var subitems: [SubmissionAISubitem]

    init(itemId: String, category: SubmissionCategory, text: String, taskIds: [String],
         projectIds: [String], planItemIds: [String] = [], evidenceIds: [String] = [],
         links: [FactLink]? = nil, subitems: [SubmissionAISubitem] = []) {
        self.itemId = itemId
        self.category = category
        self.text = text
        self.taskIds = taskIds
        self.projectIds = projectIds
        self.planItemIds = planItemIds
        self.evidenceIds = evidenceIds
        self.links = links
        self.subitems = subitems
    }

    private enum CodingKeys: String, CodingKey {
        case itemId, category, text, taskIds, projectIds, planItemIds, evidenceIds, links, subitems
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = try c.decode(String.self, forKey: .itemId)
        category = try c.decode(SubmissionCategory.self, forKey: .category)
        text = try c.decode(String.self, forKey: .text)
        taskIds = try c.decode([String].self, forKey: .taskIds)
        projectIds = try c.decode([String].self, forKey: .projectIds)
        planItemIds = try c.decode([String].self, forKey: .planItemIds)
        evidenceIds = try c.decode([String].self, forKey: .evidenceIds)
        links = try c.decodeIfPresent([FactLink].self, forKey: .links)
        subitems = try c.decodeIfPresent([SubmissionAISubitem].self, forKey: .subitems) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(itemId, forKey: .itemId)
        try c.encode(category, forKey: .category)
        try c.encode(text, forKey: .text)
        try c.encode(taskIds, forKey: .taskIds)
        try c.encode(projectIds, forKey: .projectIds)
        try c.encode(planItemIds, forKey: .planItemIds)
        try c.encode(evidenceIds, forKey: .evidenceIds)
        try c.encode(subitems, forKey: .subitems)
    }
}

struct SubmissionAISubitem: Codable, Hashable, Sendable {
    var text: String
    /// 이전 응답 호환을 위해 메타데이터가 오면 원래 세부작업과 같은지 검증한다.
    var category: SubmissionCategory?
    var taskIds: [String]?
    var planItemIds: [String]?
    var evidenceIds: [String]?
    var links: [FactLink]?

    init(text: String, category: SubmissionCategory? = nil, taskIds: [String]? = nil,
         planItemIds: [String]? = nil, evidenceIds: [String]? = nil, links: [FactLink]? = nil) {
        self.text = text
        self.category = category
        self.taskIds = taskIds
        self.planItemIds = planItemIds
        self.evidenceIds = evidenceIds
        self.links = links
    }

    private enum CodingKeys: String, CodingKey {
        case text, category, taskIds, planItemIds, evidenceIds, links
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        category = try c.decodeIfPresent(SubmissionCategory.self, forKey: .category)
        taskIds = try c.decodeIfPresent([String].self, forKey: .taskIds)
        planItemIds = try c.decodeIfPresent([String].self, forKey: .planItemIds)
        evidenceIds = try c.decodeIfPresent([String].self, forKey: .evidenceIds)
        links = try c.decodeIfPresent([FactLink].self, forKey: .links)
    }
}

struct SubmissionAIGrouping: Codable, Hashable, Sendable {
    var parentItemId: String
    var childItemIds: [String]

    init(parentItemId: String, childItemIds: [String]) {
        self.parentItemId = parentItemId
        self.childItemIds = childItemIds
    }
}

// AI가 문장을 다듬어도 앱이 계산한 업무·분류·계획과 근거 연결은 유지한다.
// 사용자 편집·포함/제외에는 적용하지 않으며 일반 SubmissionValidator와 함께 호출한다.
enum SubmissionAIContract {
    /// AI 응답을 앱 초안에 적용한다. 링크·세부작업 메타데이터는 앱 초안 값을 유지하고,
    /// 문장과 검증을 통과한 묶음 제안만 반영한다. 발견한 오류 목록을 함께 돌려준다.
    static func apply(_ output: SubmissionAIOutput, seed: SubmissionDraft,
                      facts: ReportFacts) -> (draft: SubmissionDraft,
                                               findings: [ValidationFinding]) {
        let seedItems = seed.groups.flatMap(\.items)
        let seedById = Dictionary(seedItems.map { ($0.itemId, $0) },
                                  uniquingKeysWith: { first, _ in first })
        let outputItems = output.groups.flatMap(\.items)
        let sourceById = Dictionary(facts.sources.map { ($0.id, $0) },
                                    uniquingKeysWith: { first, _ in first })
        var acceptedMemoTasks: [String: Set<String>] = [:]
        for link in facts.memoLinksAccepted {
            acceptedMemoTasks[FactSource.memoId(link.memoId), default: []].insert(link.taskId)
        }
        let knownURLs = SubmissionValidator.knownURLs(for: facts)
        var findings: [ValidationFinding] = []

        // 순서·그룹 제목은 문체에 맞춰 바꿀 수 있지만 항목 추가·삭제·중복은 안 된다.
        if outputItems.map(\.itemId).sorted() != seedItems.map(\.itemId).sorted() {
            findings.append(ValidationFinding(
                severity: .error, code: "ai_submission_items_mismatch",
                message: "AI가 앱에서 계산한 주간보고 항목을 추가하거나 누락했습니다."))
        }

        for item in outputItems {
            guard let original = seedById[item.itemId] else { continue }
            if item.category != original.category
                || item.taskIds.sorted() != original.taskIds.sorted()
                || item.projectIds.sorted() != original.projectIds.sorted()
                || item.planItemIds.sorted() != original.planItemIds.sorted() {
                findings.append(ValidationFinding(
                    severity: .error, code: "ai_submission_binding_mismatch",
                    message: "AI가 주간보고 항목의 업무·분류·프로젝트·확정 계획 연결을 변경했습니다.",
                    itemId: item.itemId))
            }

            if let links = item.links, !links.isEmpty {
                for link in links where !knownURLs.contains(link.url) {
                    findings.append(ValidationFinding(
                        severity: .error, code: "unknown_url",
                        message: "근거에 없는 URL입니다: \(link.url)", itemId: item.itemId))
                }
                if links != original.links {
                    findings.append(ValidationFinding(
                        severity: .error, code: "ai_submission_binding_mismatch",
                        message: "AI가 주간보고 항목의 앱 소유 링크를 변경했습니다.",
                        itemId: item.itemId))
                }
            }

            let originalEvidence = Set(original.evidenceIds)
            findings.append(contentsOf: evidenceFindings(
                taskIds: item.taskIds, evidenceIds: item.evidenceIds,
                originalEvidence: originalEvidence, acceptedMemoTasks: acceptedMemoTasks,
                sourceById: sourceById, itemId: item.itemId))

            if !item.subitems.isEmpty {
                if item.subitems.count != original.subitems.count {
                    findings.append(ValidationFinding(
                        severity: .error, code: "ai_submission_subitems_mismatch",
                        message: "AI가 주간보고 항목의 세부작업을 추가하거나 누락했습니다.",
                        itemId: item.itemId))
                } else {
                    for (aiSubitem, seedSubitem) in zip(item.subitems, original.subitems) {
                        let changed = (aiSubitem.category != nil && aiSubitem.category != seedSubitem.category)
                            || (aiSubitem.taskIds.map { $0.sorted() != seedSubitem.taskIds.sorted() } ?? false)
                            || (aiSubitem.planItemIds.map { $0.sorted() != seedSubitem.planItemIds.sorted() } ?? false)
                            || (aiSubitem.evidenceIds.map { $0.sorted() != seedSubitem.evidenceIds.sorted() } ?? false)
                        if changed {
                            findings.append(ValidationFinding(
                                severity: .error, code: "ai_submission_binding_mismatch",
                                message: "AI가 주간보고 세부작업의 상태·업무·계획·근거 연결을 변경했습니다.",
                                itemId: item.itemId))
                        }
                        if let links = aiSubitem.links, !links.isEmpty {
                            for link in links where !knownURLs.contains(link.url) {
                                findings.append(ValidationFinding(
                                    severity: .error, code: "unknown_url",
                                    message: "근거에 없는 URL입니다: \(link.url)", itemId: item.itemId))
                            }
                            if links != seedSubitem.links {
                                findings.append(ValidationFinding(
                                    severity: .error, code: "ai_submission_binding_mismatch",
                                    message: "AI가 주간보고 세부작업의 앱 소유 링크를 변경했습니다.",
                                    itemId: item.itemId))
                            }
                        }
                    }
                }
            }
        }

        for text in output.reviewNotes + output.warnings {
            for url in SubmissionValidator.extractURLs(from: text) where !knownURLs.contains(url) {
                findings.append(ValidationFinding(
                    severity: .error, code: "unknown_url",
                    message: "근거에 없는 URL입니다: \(url)"))
            }
        }

        let groupingFindings = validateGroupings(output.groupings, seedById: seedById)
        findings.append(contentsOf: groupingFindings)

        var appliedGroups: [SubmissionGroup] = output.groups.map { group in
            SubmissionGroup(heading: group.heading, items: group.items.map { item in
                let original = seedById[item.itemId]
                return SubmissionItem(
                    itemId: item.itemId, category: item.category, text: item.text,
                    taskIds: item.taskIds, projectIds: item.projectIds,
                    planItemIds: item.planItemIds, evidenceIds: item.evidenceIds,
                    links: original?.links ?? [],
                    subitems: mergedSubitems(item.subitems, seed: original?.subitems ?? []))
            })
        }

        if groupingFindings.isEmpty && !output.groupings.isEmpty {
            var parentOrder: [String] = []
            var childrenByParent: [String: [String]] = [:]
            for grouping in output.groupings {
                if childrenByParent[grouping.parentItemId] == nil {
                    parentOrder.append(grouping.parentItemId)
                }
                childrenByParent[grouping.parentItemId, default: []]
                    .append(contentsOf: grouping.childItemIds)
            }
            let movedIds = Set(childrenByParent.values.flatMap { $0 })
            var appliedById: [String: SubmissionItem] = [:]
            for group in appliedGroups {
                for item in group.items { appliedById[item.itemId] = item }
            }
            for parentId in parentOrder {
                guard let groupIndex = appliedGroups.firstIndex(where: { group in
                    group.items.contains { $0.itemId == parentId }
                }), let itemIndex = appliedGroups[groupIndex].items.firstIndex(where: { $0.itemId == parentId }),
                      !movedIds.contains(parentId) else { continue }
                for childId in childrenByParent[parentId] ?? [] {
                    guard let appliedChild = appliedById[childId],
                          let seedChild = seedById[childId] else { continue }
                    let subitem = SubmissionSubitem(
                        category: seedChild.category, text: appliedChild.text,
                        taskIds: seedChild.taskIds, planItemIds: seedChild.planItemIds,
                        evidenceIds: seedChild.evidenceIds, links: seedChild.links)
                    appliedGroups[groupIndex].items[itemIndex].subitems.append(subitem)
                }
            }
            appliedGroups = appliedGroups.compactMap { group in
                var copy = group
                copy.items.removeAll { movedIds.contains($0.itemId) }
                return copy.items.isEmpty ? nil : copy
            }
        }

        // 링크가 붙은 줄에서는 AI가 남긴 URL·이슈 이름 중복 표기도 앱이 정리한다.
        let cleanedGroups = appliedGroups.map { group -> SubmissionGroup in
            var copy = group
            copy.items = group.items.map { item -> SubmissionItem in
                var cleaned = item
                let labels = issueLabels(for: item.links, facts: facts)
                cleaned.text = SubmissionComposer.cleanedText(item.text, links: item.links, labels: labels)
                cleaned.subitems = item.subitems.map { subitem in
                    var copy = subitem
                    let subLabels = issueLabels(for: subitem.links, facts: facts)
                    copy.text = SubmissionComposer.cleanedText(subitem.text, links: subitem.links,
                                                               labels: subLabels)
                    return copy
                }
                return cleaned
            }
            return copy
        }

        let draft = SubmissionDraft(
            schemaVersion: output.schemaVersion, jobType: output.jobType,
            groups: cleanedGroups, reviewNotes: output.reviewNotes, warnings: output.warnings)
        return (draft, findings)
    }

    /// 기존 단위 검증 경로: AI가 만든 초안 후보가 앱 초안의 항목·연결을 보존하는지 확인한다.
    static func validate(draft: SubmissionDraft, seed: SubmissionDraft,
                         facts: ReportFacts) -> [ValidationFinding] {
        let items = draft.groups.flatMap(\.items)
        let seedItems = seed.groups.flatMap(\.items)
        let seedById = Dictionary(seedItems.map { ($0.itemId, $0) },
                                  uniquingKeysWith: { first, _ in first })
        let sourceById = Dictionary(facts.sources.map { ($0.id, $0) },
                                    uniquingKeysWith: { first, _ in first })
        var findings: [ValidationFinding] = []

        // 순서·그룹 제목은 문체에 맞춰 바꿀 수 있지만 항목 추가·삭제·중복은 안 된다.
        if items.map(\.itemId).sorted() != seedItems.map(\.itemId).sorted() {
            findings.append(ValidationFinding(
                severity: .error, code: "ai_submission_items_mismatch",
                message: "AI가 앱에서 계산한 주간보고 항목을 추가하거나 누락했습니다."))
        }

        var acceptedMemoTasks: [String: Set<String>] = [:]
        for link in facts.memoLinksAccepted {
            acceptedMemoTasks[FactSource.memoId(link.memoId), default: []].insert(link.taskId)
        }

        for item in items {
            if let original = seedById[item.itemId] {
                let subitemsChanged = item.subitems.count != original.subitems.count
                    || zip(item.subitems, original.subitems).contains { aiSubitem, seedSubitem in
                        aiSubitem.category != seedSubitem.category
                            || aiSubitem.taskIds.sorted() != seedSubitem.taskIds.sorted()
                            || aiSubitem.planItemIds.sorted() != seedSubitem.planItemIds.sorted()
                            || aiSubitem.evidenceIds.sorted() != seedSubitem.evidenceIds.sorted()
                            || aiSubitem.links != seedSubitem.links
                    }
                if item.category != original.category
                    || item.taskIds.sorted() != original.taskIds.sorted()
                    || item.projectIds.sorted() != original.projectIds.sorted()
                    || item.planItemIds.sorted() != original.planItemIds.sorted()
                    || item.links != original.links
                    || subitemsChanged {
                    findings.append(ValidationFinding(
                        severity: .error, code: "ai_submission_binding_mismatch",
                        message: "AI가 주간보고 항목의 업무·분류·프로젝트·확정 계획 연결을 변경했습니다.",
                        itemId: item.itemId))
                }
            }

            findings.append(contentsOf: evidenceFindings(
                taskIds: item.taskIds, evidenceIds: item.evidenceIds,
                originalEvidence: Set(seedById[item.itemId]?.evidenceIds ?? []),
                acceptedMemoTasks: acceptedMemoTasks, sourceById: sourceById,
                itemId: item.itemId))
        }
        return findings
    }

    // MARK: - 내부

    private static func evidenceFindings(taskIds: [String], evidenceIds: [String],
                                         originalEvidence: Set<String>,
                                         acceptedMemoTasks: [String: Set<String>],
                                         sourceById: [String: FactSource],
                                         itemId: String) -> [ValidationFinding] {
        var findings: [ValidationFinding] = []
        let taskSet = Set(taskIds)
        if taskIds.isEmpty && evidenceIds.isEmpty {
            findings.append(ValidationFinding(
                severity: .error, code: "ai_submission_missing_evidence",
                message: "업무가 없는 GitHub·Jira 이슈 항목의 evidenceIds를 비웠습니다.", itemId: itemId))
        }
        for sourceId in evidenceIds {
            // 존재하지 않는 ID는 SubmissionValidator가 unknown_evidence로 보고한다.
            guard let source = sourceById[sourceId] else { continue }
            let related: Bool
            if originalEvidence.contains(sourceId) {
                related = true // 앱이 이 줄의 근거로 계산한 기록
            } else if source.kind.usesMemoIdentity {
                related = !(acceptedMemoTasks[sourceId] ?? []).isDisjoint(with: taskSet)
            } else {
                related = source.taskId.map { taskSet.contains($0) } ?? false
            }
            if !related {
                findings.append(ValidationFinding(
                    severity: .error, code: "ai_submission_unrelated_evidence",
                    message: "AI가 해당 업무에 연결되지 않은 기록을 주간보고 근거로 사용했습니다.",
                    itemId: itemId))
            }
        }
        let missing = originalEvidence.subtracting(evidenceIds)
        if !missing.isEmpty {
            findings.append(ValidationFinding(
                severity: .error, code: "ai_submission_binding_mismatch",
                message: "AI가 주간보고 항목의 기존 근거를 삭제했습니다.", itemId: itemId))
        }
        return findings
    }

    /// 링크 URL에 해당하는 이슈 이름(중복 표기 정리용). 링크가 없는 근거는 건드리지 않는다.
    private static func issueLabels(for links: [FactLink], facts: ReportFacts) -> [String] {
        let urls = Set(links.map(\.url))
        guard !urls.isEmpty else { return [] }
        return (facts.issues ?? []).filter { issue in
            !urls.isDisjoint(with: issue.links.map(\.url))
        }.map(\.label)
    }

    private static func mergedSubitems(_ ai: [SubmissionAISubitem],
                                       seed: [SubmissionSubitem]) -> [SubmissionSubitem] {
        guard !ai.isEmpty, ai.count == seed.count else { return seed }
        return zip(seed, ai).map { seedSubitem, aiSubitem in
            var copy = seedSubitem
            copy.text = aiSubitem.text
            return copy
        }
    }

    private static func validateGroupings(_ groupings: [SubmissionAIGrouping],
                                          seedById: [String: SubmissionItem]) -> [ValidationFinding] {
        guard !groupings.isEmpty else { return [] }
        var findings: [ValidationFinding] = []
        var parentOf: [String: String] = [:]
        var edges: [String: [String]] = [:]

        for grouping in groupings {
            let parent = grouping.parentItemId
            let parentKnown = seedById[parent] != nil
            if !parentKnown {
                findings.append(ValidationFinding(
                    severity: .error, code: "ai_submission_grouping_unknown_item",
                    message: "묶음의 상위 항목이 존재하지 않습니다: \(parent)", itemId: parent))
            }
            var seenChildren = Set<String>()
            for child in grouping.childItemIds {
                if !seenChildren.insert(child).inserted {
                    findings.append(ValidationFinding(
                        severity: .error, code: "ai_submission_grouping_duplicate",
                        message: "같은 항목이 묶음에 중복되었습니다: \(child)", itemId: child))
                }
                guard let original = seedById[child] else {
                    findings.append(ValidationFinding(
                        severity: .error, code: "ai_submission_grouping_unknown_item",
                        message: "묶음의 하위 항목이 존재하지 않습니다: \(child)", itemId: child))
                    continue
                }
                if child == parent {
                    edges[parent, default: []].append(child)
                    if parentOf[child] == nil { parentOf[child] = parent }
                    continue
                }
                if !original.taskIds.isEmpty {
                    findings.append(ValidationFinding(
                        severity: .error, code: "ai_submission_grouping_not_allowed",
                        message: "업무가 연결된 항목은 묶음으로 옮길 수 없습니다: \(child)", itemId: child))
                }
                if !original.subitems.isEmpty {
                    findings.append(ValidationFinding(
                        severity: .error, code: "ai_submission_grouping_depth",
                        message: "세부작업이 있는 항목은 다른 항목 아래로 옮길 수 없습니다: \(child)",
                        itemId: child))
                }
                if parentOf[child] != nil {
                    findings.append(ValidationFinding(
                        severity: .error, code: "ai_submission_grouping_duplicate",
                        message: "항목이 여러 묶음에 속합니다: \(child)", itemId: child))
                } else {
                    parentOf[child] = parent
                }
                if parentKnown {
                    edges[parent, default: []].append(child)
                }
            }
        }

        if containsCycle(edges) {
            findings.append(ValidationFinding(
                severity: .error, code: "ai_submission_grouping_cycle",
                message: "묶음에 순환 관계가 있습니다.", itemId: nil))
        } else {
            let parentNodes = Set(edges.keys)
            if let offending = parentOf.keys.sorted().first(where: { parentNodes.contains($0) }) {
                findings.append(ValidationFinding(
                    severity: .error, code: "ai_submission_grouping_depth",
                    message: "묶음은 두 단계를 넘을 수 없습니다: \(offending)", itemId: offending))
            }
        }
        return findings
    }

    private static func containsCycle(_ edges: [String: [String]]) -> Bool {
        var state: [String: Int] = [:]
        func visit(_ node: String) -> Bool {
            if state[node] == 1 { return true }
            if state[node] == 2 { return false }
            state[node] = 1
            for next in edges[node] ?? [] where visit(next) { return true }
            state[node] = 2
            return false
        }
        for node in edges.keys where visit(node) { return true }
        return false
    }
}
