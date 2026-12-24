import Foundation

/// 기간 안의 GitHub·Jira 이벤트를 이슈·PR·브랜치 하나로 묶은 보고 단위. 앱이 결정적으로 계산한다.
/// 이벤트 원문은 그대로 sources에 있고, 여기에는 그 근거 ID와 확인된 사실만 둔다.
public struct FactIssue: Codable, Hashable, Sendable {
    public var id: String
    public var source: FactSourceKind
    /// 화면과 문장에 쓰는 이름: "PAY-12", "repo#42", "repo"
    public var label: String
    public var title: String
    /// 제출용 분류. 등록·리뷰·필드 변경만 있어 실적으로 단정할 수 없으면 nil.
    public var category: SubmissionCategory?
    /// 기간 안에 확인된 변화: "진행 중 → 완료", "PR 병합"
    public var detail: String
    public var projectIds: [String]
    /// 연결을 승인했거나, 업무 제목·체크리스트·링크에 이 이슈가 적혀 있는 업무
    public var taskIds: [String]
    public var evidenceIds: [String]
    /// 이슈·PR·push 기록의 URL(본문 URL 포함), 종류 이름과 함께 중복 없이
    public var links: [FactLink]

    /// 보고 문장. 이슈 이름을 함께 적어 원본을 찾을 수 있게 한다.
    var text: String {
        if title.isEmpty { return label }
        return source == .jira ? "\(label) \(title)" : "\(title) (\(label))"
    }
}

extension FactIssue {
    private enum CodingKeys: String, CodingKey {
        case id, source, label, title, category, detail, projectIds, taskIds, evidenceIds, links
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        source = try c.decode(FactSourceKind.self, forKey: .source)
        label = try c.decode(String.self, forKey: .label)
        title = try c.decode(String.self, forKey: .title)
        category = try c.decodeIfPresent(SubmissionCategory.self, forKey: .category)
        detail = try c.decode(String.self, forKey: .detail)
        projectIds = try c.decode([String].self, forKey: .projectIds)
        taskIds = try c.decode([String].self, forKey: .taskIds)
        evidenceIds = try c.decode([String].self, forKey: .evidenceIds)
        links = try c.decodeIfPresent([FactLink].self, forKey: .links) ?? []
    }
}

extension ReportFacts {
    /// 상세 리포트에 쓸 업무·기록이 하나도 없는지. 이때는 AI를 부르지 않고 '기록 없음'만 남긴다.
    var hasNoPerformanceItems: Bool { tasks.isEmpty && sources.isEmpty }

    /// 근거가 모두 이 이슈의 것이면 그 이슈. 업무 없는 항목이 어느 이슈를 말하는지 확인할 때 쓴다.
    func issue(citedBy evidenceIds: [String]) -> FactIssue? {
        guard !evidenceIds.isEmpty else { return nil }
        return issues?.first { Set(evidenceIds).isSubset(of: $0.evidenceIds) }
    }

    /// "PAY-12 분석"의 이슈 번호를 수치("12분")로 읽지 않도록 이름을 지운 문장.
    func removingIssueLabels(from text: String) -> String {
        (issues ?? []).reduce(text) { $0.replacingOccurrences(of: $1.label, with: " ") }
    }

    /// 보고서 본문과 AI 입력에 쓸 사실. 업무에 연결하지 않은 메모는 개인 기록이므로 뺀다.
    /// 제출용에서는 업무에 연결하지 않은 AI 세션 기록도 뺀다. 저장하는 사본과 원본 변경 감지는 전체 사실을 쓴다.
    func reportable() -> (facts: ReportFacts, excludedMemoCount: Int) {
        let linked = Set(memoLinksAccepted.map { FactSource.memoId($0.memoId) })
        var result = self
        result.sources.removeAll { source in
            !linked.contains(source.id) && (source.kind == .memo || (family == .submission && source.kind == .agent))
        }
        let excluded = sources.filter { $0.kind == .memo && !linked.contains($0.id) }.count
        let used = Set(result.tasks.flatMap(\.projectIds) + result.sources.flatMap(\.projectIds)
            + (result.issues ?? []).flatMap(\.projectIds))
        result.projects.removeAll { !used.contains($0.id) }
        return (result, excluded)
    }
}

enum ReportIssueBuilder {
    private struct Event {
        var sourceId: String
        var display: ActivityDisplayMetadata
        var projectIds: [String]
        var url: String
        var bodyURLs: [String]
    }

    private struct Group {
        var key: String
        var source: FactSourceKind
        var label: String
        var events: [Event] = []
        /// 이 이슈로 합친 PR·push
        var attached: [Event] = []
        var all: [Event] { events + attached }
        var title: String { events.reversed().lazy.compactMap { nonempty($0.display.title) }.first ?? "" }
    }

    /// `records`는 기간 안에서 발생한 순서로 넣는다.
    static func build(records: [ImportedActivityRecord], tasks: [FactTask], taskURLs: [String: Set<String>],
                      acceptedLinks: [AcceptedMemoLink], projects: [FactProject]) -> [FactIssue] {
        var order: [String] = []
        var groups: [String: Group] = [:]
        for record in records {
            guard let identity = identity(record) else { continue }
            if groups[identity.key] == nil {
                order.append(identity.key)
                groups[identity.key] = Group(key: identity.key, source: record.source == .github ? .github : .jira,
                                             label: identity.label)
            }
            groups[identity.key]!.events.append(Event(sourceId: FactSource.memoId(record.id), display: record.display,
                                                      projectIds: record.memo.projectIds, url: record.sourceURL,
                                                      bodyURLs: LinkExtractor.urls(in: record.memo.body)))
        }

        // PR·push가 Jira 이슈의 작업이면 한 줄로 합친다. 제목이나 브랜치에 적힌 키만 근거로 쓴다.
        let jiraKeys = Dictionary(order.compactMap { key in groups[key]!.source == .jira ? (groups[key]!.label, key) : nil },
                                  uniquingKeysWith: { first, _ in first })
        let pullRequestBranches = Dictionary(order.flatMap { key in
            groups[key]!.events.compactMap { event -> (String, String)? in
                guard event.display.kind != .githubPush, let repository = event.display.repository,
                      let branch = event.display.branch else { return nil }
                return ("\(repository)@\(branch)", key)
            }
        }, uniquingKeysWith: { first, _ in first })
        var merged = Set<String>()
        for pushes in [true, false] {
            for key in order where !merged.contains(key) {
                guard let group = groups[key], group.source == .github,
                      (group.events.first?.display.kind == .githubPush) == pushes else { continue }
                let target = jiraTarget(group, jiraKeys) ?? (pushes ? pullRequestBranches[key] : nil)
                guard let target, target != key else { continue }
                groups[target]!.attached += group.all
                merged.insert(key)
            }
        }

        let taskTexts = tasks.map { task in
            (id: task.id, text: ([task.title] + task.checklist.map(\.text)).joined(separator: "\n"), urls: taskURLs[task.id] ?? [])
        }
        return order.filter { !merged.contains($0) }.compactMap { key in
            let group = groups[key]!
            let events = group.all
            // 병합 커밋뿐인 push는 해당 PR과 같은 작업을 반복한다.
            if group.events.allSatisfy({ $0.display.kind == .githubPush && ($0.display.title ?? "").hasPrefix("Merge ") }) { return nil }
            let evidence = unique(events.map(\.sourceId))
            let links = Set(acceptedLinks.filter { evidence.contains(FactSource.memoId($0.memoId)) }.map(\.taskId))
            let urls = Set(events.map(\.url))
            // 저장소 이름만으로는 어느 업무인지 알 수 없으므로 push는 승인한 연결만 쓴다.
            let isPush = group.events.first?.display.kind == .githubPush
            let taskIds = taskTexts.filter { task in
                links.contains(task.id) || (!isPush && (mentions(group.label, in: task.text) || !task.urls.isDisjoint(with: urls)))
            }.map(\.id)
            var projectIds = unique(events.flatMap(\.projectIds))
            if projectIds.isEmpty {
                let related = unique(tasks.filter { taskIds.contains($0.id) }.flatMap(\.projectIds))
                projectIds = related.count == 1 ? related : projects.filter { matches($0.name, group) }.prefix(1).map(\.id)
            }
            let issueLinks = FactLinkBuilder.links(urls: unique(events.flatMap { [$0.url] + $0.bodyURLs }))
            return FactIssue(id: "issue:\(key)", source: group.source, label: group.label, title: group.title,
                             category: category(group), detail: detail(group), projectIds: projectIds.sorted(),
                             taskIds: taskIds, evidenceIds: evidence, links: issueLinks)
        }
    }

    // MARK: - 이슈 식별

    private static func identity(_ record: ImportedActivityRecord) -> (key: String, label: String)? {
        let display = record.display
        switch display.kind {
        case .jiraCreated, .jiraTransition, .jiraUpdated, .jiraWorklog:
            return display.issueKey.map { ("jira:\($0)", $0) }
        case .githubPullRequest, .githubReview, .githubIssue:
            guard let repository = display.repository, let number = display.number else { return nil }
            return ("\(repository)#\(number)", "\(shortName(repository))#\(number)")
        case .githubPush:
            guard let repository = display.repository else { return nil }
            return ("\(repository)@\(display.branch ?? "")", shortName(repository))
        case .agentSession, .unknown: return nil
        }
    }

    private static func shortName(_ repository: String) -> String {
        repository.split(separator: "/").last.map(String.init) ?? repository
    }

    private static let jiraKey = try! NSRegularExpression(pattern: "(?i)(?<![A-Za-z0-9])[A-Z][A-Z0-9_]+-[1-9][0-9]*(?![0-9])")

    private static func jiraTarget(_ group: Group, _ keys: [String: String]) -> String? {
        for text in group.events.flatMap({ [$0.display.title, $0.display.branch] }).compactMap({ $0 }) {
            for match in jiraKey.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range, in: text), let key = keys[text[range].uppercased()] { return key }
            }
        }
        return nil
    }

    /// "PAY-1"이 "PAY-12"를 가리키지 않도록 앞뒤가 이어지는 글자면 제외한다.
    private static func mentions(_ label: String, in text: String) -> Bool {
        let pattern = "(?i)(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: label) + "(?![0-9A-Za-z])"
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    /// 프로젝트 이름이 저장소 이름이나 Jira 프로젝트 키와 같을 때만 그 프로젝트로 본다.
    private static func matches(_ project: String, _ group: Group) -> Bool {
        let name = project.trimmingCharacters(in: .whitespaces).lowercased()
        var candidates = group.all.compactMap(\.display.repository).flatMap { [$0, shortName($0)] }
        if group.source == .jira { candidates.append(String(group.label.prefix { $0 != "-" })) }
        return candidates.contains { $0.lowercased() == name }
    }

    // MARK: - 분류와 설명

    /// Jira 상태 분류(statusCategory)가 있으면 그것을, 없으면 흔히 쓰는 완료 상태 이름만 완료로 본다.
    private static func isDone(_ display: ActivityDisplayMetadata) -> Bool {
        if let category = display.statusCategory { return category == "done" }
        let name = (display.statusTo ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return ["done", "closed", "resolved", "complete", "completed", "완료", "완료됨", "종료", "종료됨", "해결", "해결됨", "닫힘"].contains(name)
    }

    private static func category(_ group: Group) -> SubmissionCategory? {
        guard group.source == .jira else { return gitHubCategory(group.all) }
        // PR이 병합돼도 Jira에서 완료로 옮긴 기록이 없으면 이슈는 진행 중이다.
        return jiraCategory(group.events) ?? (gitHubCategory(group.attached) == nil ? nil : .inProgress)
    }

    private static func jiraCategory(_ events: [Event]) -> SubmissionCategory? {
        let transitions = events.map(\.display).filter { $0.kind == .jiraTransition && $0.statusTo != nil }
        if let last = transitions.last {
            if isDone(last) { return .completed }
            if last.statusCategory != "new" { return .inProgress }
        }
        return events.contains { $0.display.kind == .jiraWorklog } ? .inProgress : nil
    }

    private static func gitHubCategory(_ events: [Event]) -> SubmissionCategory? {
        // 다른 사람의 PR을 리뷰하거나 대신 병합한 것은 내 실적으로 단정하지 않는다.
        let isOthers = events.contains { $0.display.authoredByMe == false }
        var result: SubmissionCategory?
        for display in events.map(\.display) {
            switch (display.kind, display.action) {
            case (.githubPullRequest, "merged") where !isOthers: result = .completed
            case (.githubPullRequest, "closed") where result != .completed: result = nil
            case (.githubPullRequest, "opened"), (.githubPullRequest, "reopened"), (.githubPullRequest, "synchronize"),
                 (.githubPullRequest, "ready_for_review"):
                if !isOthers, result != .completed { result = .inProgress }
            case (.githubIssue, "closed"): result = .completed
            case (.githubIssue, "reopened"): result = .inProgress
            // 커밋 내용을 모르는 push는 무엇을 했는지 말할 수 없다.
            case (.githubPush, _) where nonempty(display.title) != nil && !isOthers: result = result ?? .inProgress
            default: break
            }
        }
        return result
    }

    private static func detail(_ group: Group) -> String {
        var parts: [String] = []
        let transitions = group.events.map(\.display).filter { $0.kind == .jiraTransition && $0.statusTo != nil }
        if let to = transitions.last?.statusTo { parts.append(transitions.first?.statusFrom.map { "\($0) → \(to)" } ?? to) }
        for event in group.all {
            switch (event.display.kind, event.display.action) {
            case (.jiraCreated, _): parts.append("이슈 등록")
            case (.jiraWorklog, _): parts.append("작업 시간 기록")
            case (.jiraUpdated, _): parts.append("이슈 내용 변경")
            case (.githubPullRequest, "merged"): parts.append(event.display.authoredByMe == false ? "다른 사람의 PR 병합" : "PR 병합")
            case (.githubPullRequest, "opened"): parts.append("PR 등록")
            case (.githubPullRequest, "closed"): parts.append("PR 닫음")
            case (.githubPullRequest, _): parts.append("PR 변경")
            case (.githubReview, _): parts.append("PR 리뷰")
            case (.githubIssue, "opened"): parts.append("이슈 등록")
            case (.githubIssue, "closed"): parts.append("이슈 닫음")
            case (.githubIssue, _): parts.append("이슈 변경")
            case (.githubPush, _): parts.append("커밋 push")
            default: break
            }
        }
        return unique(parts).joined(separator: ", ")
    }

    private static func nonempty(_ value: String?) -> String? { ActivityDisplayMetadata.nonempty(value) }

    private static func unique<T: Hashable>(_ values: [T]) -> [T] {
        var seen = Set<T>()
        return values.filter { seen.insert($0).inserted }
    }
}
