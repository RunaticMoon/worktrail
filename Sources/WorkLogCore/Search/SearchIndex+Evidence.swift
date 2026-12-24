import Foundation

// 기록 기반 AI 답변의 근거 후보를 고른다. 모든 후보는 사용자가 고른 유형·프로젝트·기간 필터를 통과한다.
extension SearchIndex {
    private struct Candidate {
        var hit: SearchHit
        var score: Double
    }

    /// 질문과 관련이 큰 순서의 근거. 외부 AI에 보낼 수 없는 기록은 제외한다.
    func evidence(for question: GroundedQuestion, scope: GroundedAnswerScope, limit: Int) throws -> [EvidenceRef] {
        guard limit > 0 else { return [] }
        var candidates: [SearchHitKey: Candidate] = [:]

        func find(_ text: String = "", range: DateRange? = nil, ids: [String]? = nil,
                  types: Set<SearchSourceType>? = nil, limit: Int) throws -> [SearchHit] {
            var query = SearchQuery(text: text, types: types ?? scope.types, projectIds: scope.projectIds,
                                    range: scope.range ?? range, limit: limit)
            if let types, let allowed = scope.types { query.types = types.intersection(allowed) }
            guard let ids else { return try search(query) }
            var hits: [SearchHit] = []
            // SQLite 바인딩 개수 제한을 넘지 않게 나눈다.
            for start in stride(from: 0, to: ids.count, by: 400) {
                query.sourceIds = Array(ids[start..<min(start + 400, ids.count)])
                hits += try search(query)
            }
            return hits
        }
        func add(_ hits: [SearchHit], _ score: Double) {
            for hit in hits {
                // 리포트는 원문 기록을 다시 정리한 글이므로 원문보다 뒤에 둔다.
                let value = hit.sourceType == .report ? score / 2 : score
                candidates[hit.key, default: Candidate(hit: hit, score: 0)].score += value
            }
        }

        // 1) 핵심 낱말. 여러 낱말이 맞을수록 앞에 온다.
        for term in question.terms { add(try find(term, limit: 300), 3) }
        let matchedByText = !candidates.isEmpty
        let matchedTasks = candidates.values.filter { $0.hit.sourceType == .task }
            .sorted { ($0.score, $1.hit.sourceId) > ($1.score, $0.hit.sourceId) }.prefix(10)

        // 2) 낱말로 찾은 업무의 최근 진행 기록. 진행 기록 본문에는 업무 제목이 없을 수 있다.
        for task in matchedTasks {
            let ids = try recentActivityIds(taskId: task.hit.sourceId, limit: 8)
            let missing = ids.filter { candidates[SearchHitKey(sourceType: .activity, sourceId: $0)] == nil }
            add(try find(ids: missing, types: [.activity], limit: 8), task.score - 1)
        }

        // 3) 상태·마감. 낱말로도 찾았으면 보조 근거로 일부만 더한다.
        let tasks = question.statuses.isEmpty && !question.asksDueDate ? [] : try repo.tasks()
        let expansion = matchedByText ? 10 : limit
        if !question.statuses.isEmpty {
            let changed = try question.range.map { range in
                Set(try repo.events(in: range).filter {
                    $0.scopeType == .task && $0.toStatus.map(question.statuses.contains) == true
                }.map(\.taskId))
            } ?? []
            let inPeriod = tasks.filter { changed.contains($0.id) }
            add(try find(ids: inPeriod.map(\.id), types: [.task], limit: expansion), 3)
            let current = tasks.filter { task in task.cachedStatus.map(question.statuses.contains) == true }
            let hits = try find(ids: current.map(\.id), types: [.task], limit: expansion)
            add(hits, 2)
            for hit in hits.prefix(10) {
                let ids = try recentActivityIds(taskId: hit.sourceId, limit: 2)
                add(try find(ids: ids, types: [.activity], limit: 2), 1)
            }
        }
        if question.asksDueDate {
            let open = tasks.filter { $0.dueOn != nil && $0.cachedStatus != .completed && $0.cachedStatus != .cancelled }
                .sorted { ($0.dueOn!, $0.id) < ($1.dueOn!, $1.id) }
            add(try find(ids: open.prefix(expansion).map(\.id), types: [.task], limit: expansion), 2)
        }

        // 4) 기간. 질문이 말한 기간의 기록을 앞에 두되, 낱말로 찾은 다른 시기의 기록도 남긴다.
        if let range = question.range {
            for (key, candidate) in candidates where candidate.hit.sourceType != .task {
                if let date = candidate.hit.workDate, range.contains(date) { candidates[key]?.score += 2 }
            }
            if question.terms.isEmpty || !matchedByText {
                let types: Set<SearchSourceType> = [.memo, .activity, .github, .jira, .agent]
                add(try find(range: range, types: types, limit: limit), 2)
                if question.statuses.isEmpty {
                    let changed = Set(try repo.events(in: range).filter { $0.scopeType == .task }.map(\.taskId))
                    add(try find(ids: changed.sorted(), types: [.task], limit: limit), 1.5)
                }
            }
        }

        let ordered = candidates.values.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.hit.workDate != rhs.hit.workDate {
                return (lhs.hit.workDate?.iso ?? "") > (rhs.hit.workDate?.iso ?? "")
            }
            if lhs.hit.sourceId != rhs.hit.sourceId { return lhs.hit.sourceId < rhs.hit.sourceId }
            return lhs.hit.sourceType.rawValue < rhs.hit.sourceType.rawValue
        }
        var refs: [EvidenceRef] = []
        for candidate in ordered {
            if refs.count >= limit { break }
            let hit = candidate.hit
            guard try allowsExternalAI(sourceType: hit.sourceType, sourceID: hit.sourceId) else { continue }
            refs.append(EvidenceRef(id: "\(hit.sourceType.canonicalSourceType.rawValue):\(hit.sourceId)",
                                    sourceType: hit.sourceType, sourceId: hit.sourceId, workDate: hit.workDate,
                                    snippet: hit.snippet, text: try evidenceText(hit, terms: question.terms)))
        }
        return refs
    }

    private func recentActivityIds(taskId: String, limit: Int) throws -> [String] {
        try repo.activities(taskId: taskId)
            .sorted { ($0.workDate, $0.recordedAt, $0.id) > ($1.workDate, $1.recordedAt, $1.id) }
            .prefix(limit).map(\.id)
    }

    // MARK: - AI에 보내는 원문

    /// 근거 한 건의 최대 길이(문자).
    static let evidenceTextLimit = 1_500

    /// 화면용 120자 조각이 아니라 답변에 필요한 원문과, 업무라면 상태·마감·체크리스트를 함께 보낸다.
    private func evidenceText(_ hit: SearchHit, terms: [String]) throws -> String {
        switch hit.sourceType {
        case .task:
            guard let task = try repo.task(id: hit.sourceId) else { return hit.snippet }
            return Self.window(try taskSummary(task), terms: [])
        case .activity:
            guard let activity = try repo.activity(id: hit.sourceId) else { return hit.snippet }
            let task = try repo.task(id: activity.taskId)
            var header = "업무: \(task?.title ?? "")"
            if let status = task?.cachedStatus { header += " (현재 상태: \(status.koreanLabel))" }
            if !hit.projectNames.isEmpty { header += " · 프로젝트: " + hit.projectNames.joined(separator: ", ") }
            return header + "\n진행 기록: " + Self.window(activity.body, terms: terms)
        case .memo, .github, .jira, .agent, .report:
            return Self.window(try documentText(hit.key) ?? hit.snippet, terms: terms)
        }
    }

    private func taskSummary(_ task: WorkTask) throws -> String {
        let events = try repo.events(taskId: task.id)
        let state = StateReplay.replay(events, through: nil, knownAt: nil)
        let applied = Set(state.appliedEventIds)
        var lines = ["업무: \(task.title)"]
        if let status = state.taskStatus(task.id) ?? task.cachedStatus { lines.append("현재 상태: \(status.koreanLabel)") }
        let history = events.filter { applied.contains($0.id) && $0.scopeType == .task && $0.scopeId == task.id }
            .sorted { ($0.effectiveDate, $0.effectiveOrder) < ($1.effectiveDate, $1.effectiveOrder) }
            .compactMap { event in
                event.toStatus.map { status in
                    "\(event.effectiveDate.iso) \(status.koreanLabel)" + (event.note.flatMap { $0.isEmpty ? nil : "(\($0))" } ?? "")
                }
            }
        if !history.isEmpty { lines.append("상태 변경: " + history.suffix(12).joined(separator: " → ")) }
        if let due = task.dueOn { lines.append("마감일: \(due.iso)") }
        let projects = try repo.taskProjects(taskId: task.id).compactMap { link in
            try repo.project(id: link.projectId).map { project in
                project.name + (state.projectStatus(taskId: task.id, projectId: link.projectId)
                    .map { "(\($0.koreanLabel))" } ?? "")
            }
        }
        if !projects.isEmpty { lines.append("프로젝트: " + projects.joined(separator: ", ")) }
        let checklist = try repo.checklistItems(taskId: task.id)
        if !checklist.isEmpty {
            lines.append("체크리스트: " + checklist.map {
                (state.checklistStatus($0.id) == .completed ? "[완료] " : "[미완료] ") + $0.text
            }.joined(separator: " / "))
        }
        return lines.joined(separator: "\n")
    }

    /// 길면 첫 일치 위치 주변을 남긴다.
    static func window(_ text: String, terms: [String]) -> String {
        guard text.count > evidenceTextLimit else { return text }
        let matches = terms.compactMap { text.range(of: $0, options: .caseInsensitive)?.lowerBound }
        let first = matches.min().map { text.distance(from: text.startIndex, to: $0) } ?? 0
        let offset = min(max(0, first - 300), text.count - evidenceTextLimit)
        let start = text.index(text.startIndex, offsetBy: offset)
        let body = String(text[start...].prefix(evidenceTextLimit))
        return (offset > 0 ? "…" : "") + body + (offset + evidenceTextLimit < text.count ? "…" : "")
    }
}
