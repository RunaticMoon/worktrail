import Foundation
import Crypto

// MARK: - 리포트 사실 생성기 (DAY-01~03 / WEEK-01 / PERF-01~02 / QUIZ-02)
//
// 저장소 원본에서 특정 기간·상태 기준 시점·"그때 알던 정보(knownAt)"로 `ReportFacts`를
// 결정적으로 만든다. 문장 생성·AI·리포트 저장은 하지 않는다.
//
// - 이벤트는 항상 `StateReplay`로 knownAt 필터·정정 반영 후 재생한다.
// - 상태 기준 시점: range.endExclusive 지역 자정(periods.stateCutoff).
// - Secret/vault 자료형은 이 코드에서 참조하지 않는다.
public final class ReportFactsBuilder: @unchecked Sendable {
    private let repo: WorkRepository
    private let periods: Periods
    private let planService: WeekPlanService

    public init(repo: WorkRepository, periods: Periods, planService: WeekPlanService) {
        self.repo = repo
        self.periods = periods
        self.planService = planService
    }

    // MARK: - 범용 빌드

    /// range [start, endExclusive) / 상태 기준 = range.endExclusive 자정(periods.stateCutoff) /
    /// knownAt 이후 기록 제외. planRange가 주어지면 그 주의 확정 계획을 넣는다.
    public func build(family: ReportFamily, periodType: PeriodType, range: DateRange,
                      knownAt: Date, planRange: DateRange? = nil) throws -> ReportFacts {
        let calendar = periods.calendar
        let through = calendar.adding(days: -1, to: range.endExclusive)
        let beforeStart = calendar.adding(days: -1, to: range.start)

        let protected = try TaskDisclosurePolicy(repo: repo).protectedTaskIDs()
        let allEvents = try repo.allEvents().filter { !protected.contains($0.taskId) }
        let cutoffReplay = StateReplay.replay(allEvents, through: through, knownAt: knownAt)
        let startReplay = StateReplay.replay(allEvents, through: beforeStart, knownAt: knownAt)
        let effective = StateReplay.effectiveEvents(allEvents, knownAt: knownAt)

        let confirmedPlans: [FactPlanItem]
        if let planRange {
            confirmedPlans = try planService.confirmedFacts(weekStart: planRange.start, knownAt: knownAt).filter { !protected.contains($0.taskId) }
        } else {
            confirmedPlans = []
        }
        let plannedTaskIds = Set(confirmedPlans.map(\.taskId))

        let rangeActivities = try repo.activities(in: range).filter { $0.recordedAt <= knownAt && !protected.contains($0.taskId) }
        let activityTaskIds = Set(rangeActivities.map(\.taskId))

        var factTasks: [FactTask] = []
        for task in try repo.tasks() where !protected.contains(task.id) {
            guard createdByKnownAt(task, effective: effective, knownAt: knownAt) else { continue }

            let statusAtCutoff = cutoffReplay.taskStatus(task.id)
            let hasActivity = activityTaskIds.contains(task.id)
            let hasEventInRange = effective.contains {
                $0.taskId == task.id && range.contains($0.effectiveDate)
            }
            let isPlanned = plannedTaskIds.contains(task.id)

            let include: Bool
            if let statusAtCutoff {
                include = hasActivity || hasEventInRange || statusAtCutoff == .inProgress || isPlanned
            } else {
                // 상태가 없으면(생성·유효 사건이 knownAt/through 밖) 확정 계획이 참조할 때만 포함.
                include = isPlanned
            }
            guard include else { continue }

            factTasks.append(try makeFactTask(task, through: through, range: range, allEvents: allEvents,
                                              effective: effective, rangeActivities: rangeActivities,
                                              cutoffReplay: cutoffReplay, startReplay: startReplay,
                                              knownAt: knownAt))
        }

        let (sources, collected) = try makeSources(range: range, rangeActivities: rangeActivities, knownAt: knownAt)

        let taskIds = Set(factTasks.map(\.id))
        let sourceIds = Set(sources.map(\.id))
        let memoLinksAccepted = try repo.memoTaskLinks(status: .accepted)
            .filter { link in
                let decided = link.decidedAt ?? link.createdAt
                guard decided <= knownAt, !protected.contains(link.taskId) else { return false }
                return sourceIds.contains(FactSource.memoId(link.memoId)) || taskIds.contains(link.taskId)
            }
            .map { AcceptedMemoLink(memoId: $0.memoId, taskId: $0.taskId) }

        let allProjects = try repo.projects().map { FactProject(id: $0.id, name: $0.name) }
        let sourceURLs = Dictionary(sources.map { ($0.id, Set($0.links.map(\.url))) },
                                    uniquingKeysWith: { first, _ in first })
        let issues = ReportIssueBuilder.build(
            records: collected, tasks: factTasks,
            taskURLs: Dictionary(uniqueKeysWithValues: factTasks.map { task in
                let urls = task.links.map(\.url)
                    + task.checklist.flatMap { $0.links.map(\.url) }
                    + task.activitySourceIds.flatMap { sourceURLs[$0] ?? [] }
                return (task.id, Set(urls))
            }),
            acceptedLinks: memoLinksAccepted, projects: allProjects)

        var referencedProjectIds = Set(issues.flatMap(\.projectIds))
        for task in factTasks { referencedProjectIds.formUnion(task.projectIds) }
        for source in sources { referencedProjectIds.formUnion(source.projectIds) }
        let projects = try referencedProjectIds.sorted().map { id in
            FactProject(id: id, name: try repo.project(id: id)?.name ?? id)
        }

        let projectCompletionEventCount = effective.filter {
            $0.scopeType == .taskProject && $0.kind == .completed && range.contains($0.effectiveDate)
        }.count

        let metrics = ReportMetrics(
            uniqueTaskCount: factTasks.count,
            activityCount: sources.filter { $0.kind == .activity }.count,
            completionEventCount: factTasks.reduce(0) { $0 + $1.completionDatesInRange.count },
            completedTaskCount: factTasks.filter {
                $0.statusAtCutoff == .completed && !$0.completionDatesInRange.isEmpty
            }.count,
            projectAssociationCount: factTasks.reduce(0) { $0 + $1.projectIds.count },
            projectCompletionEventCount: projectCompletionEventCount)

        return ReportFacts(family: family, periodType: periodType, timezone: calendar.timeZone.identifier,
                           generatedAt: repo.clock.now(), range: range,
                           statusCutoff: periods.stateCutoff(of: range), knownAt: knownAt,
                           planRange: planRange, projects: projects, tasks: factTasks, sources: sources,
                           confirmedPlans: confirmedPlans, memoLinksAccepted: memoLinksAccepted,
                           metrics: metrics, issues: issues.isEmpty ? nil : issues)
    }

    // MARK: - 제출용 주간보고

    /// (previous, plan) = periods.submissionWeek(reportDate). range = previous, planRange = plan.
    /// confirmedPlans = planService.confirmedFacts(weekStart: plan.start).
    public func submissionFacts(reportDate: WorkDate, knownAt: Date) throws -> ReportFacts {
        let (previous, plan) = periods.submissionWeek(reportDate: reportDate)
        return try build(family: .submission, periodType: .weekly, range: previous,
                         knownAt: knownAt, planRange: plan)
    }

    // MARK: - digest

    /// generatedAt·knownAt을 제외한 내용의 SHA256 hex (StableJSON). 원본 변화 감지·스냅샷 digest용.
    /// knownAt은 필터링 기준일 뿐 내용이 아니므로, 필터 결과(포함된 원본)가 같으면 digest가 같아야 한다.
    public static func digest(_ facts: ReportFacts) throws -> String {
        let data = try StableJSON.encode(normalizedForDigest(facts))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 이 변경 전 앱이 저장한 스냅샷 digest와 같은 원본인지 비교한다.
    /// 새 스냅샷은 현재 필드를 모두 담은 digest를, 이전 스냅샷은 새 필드가 없던 형식의 digest를 쓴다.
    public static func matchesSnapshotDigest(_ storedDigest: String, facts: ReportFacts) throws -> Bool {
        if storedDigest == (try digest(facts)) { return true }
        return storedDigest == (try legacyDigest(facts))
    }

    /// 새 링크·체크리스트 완료 시점 필드가 생기기 전 형식의 digest. 이전 저장 스냅샷 호환에만 쓴다.
    static func legacyDigest(_ facts: ReportFacts) throws -> String {
        let data = try StableJSON.encode(normalizedForDigest(facts))
        let object = try JSONSerialization.jsonObject(with: data)
        let stripped = strippingLinkFields(object)
        let legacy = try JSONSerialization.data(withJSONObject: stripped,
                                                options: [.sortedKeys, .withoutEscapingSlashes])
        return SHA256.hash(data: legacy).map { String(format: "%02x", $0) }.joined()
    }

    private static func normalizedForDigest(_ facts: ReportFacts) -> ReportFacts {
        var normalized = facts
        normalized.generatedAt = Date(timeIntervalSince1970: 0)
        normalized.knownAt = Date(timeIntervalSince1970: 0)
        // 이슈 묶음은 sources에서 계산한 값이다. 묶는 방법이 바뀌어도 원본이 바뀐 것은 아니다.
        normalized.issues = nil
        let referenced = Set(facts.tasks.flatMap(\.projectIds) + facts.sources.flatMap(\.projectIds))
        if facts.issues != nil { normalized.projects.removeAll { !referenced.contains($0.id) } }
        return normalized
    }

    private static func strippingLinkFields(_ value: Any) -> Any {
        if var dictionary = value as? [String: Any] {
            for key in ["links", "completedOn", "completedInRange"] {
                dictionary.removeValue(forKey: key)
            }
            return dictionary.mapValues(strippingLinkFields)
        }
        if let array = value as? [Any] {
            return array.map(strippingLinkFields)
        }
        return value
    }

    // MARK: - 내부

    private static let earliest = WorkDate(year: 1, month: 1, day: 1)

    /// knownAt까지 기록된 Task 생성 사건이 있으면 true. 없으면 row의 createdAt으로 판단한다.
    private func createdByKnownAt(_ task: WorkTask, effective: [DomainEvent], knownAt: Date) -> Bool {
        let hasCreated = effective.contains {
            $0.scopeType == .task && $0.scopeId == task.id && $0.kind == .created
        }
        return hasCreated || task.createdAt <= knownAt
    }

    private func makeFactTask(_ task: WorkTask, through: WorkDate, range: DateRange,
                              allEvents: [DomainEvent], effective: [DomainEvent],
                              rangeActivities: [Activity], cutoffReplay: ReplayResult,
                              startReplay: ReplayResult, knownAt: Date) throws -> FactTask {
        // through 날짜에 유효했던 연결(그 시점 이력)만 사용한다.
        let links = try repo.taskProjects(taskId: task.id, activeOn: through)
            .sorted { ($0.linkedOn, $0.projectId) < ($1.linkedOn, $1.projectId) }
        let projectIds = links.map(\.projectId)

        var projectStatuses: [String: TaskStatus] = [:]
        for link in links where link.trackingEnabled {
            if let status = cutoffReplay.projectStatus(taskId: task.id, projectId: link.projectId) {
                projectStatuses[link.projectId] = status
            }
        }

        let checklist = try repo.checklistItems(taskId: task.id).map { item in
            let completionDates = StateReplay.completionDates(
                scopeType: .checklistItem, scopeId: item.id, allEvents, knownAt: knownAt, through: through)
            return FactChecklistItem(
                id: item.id, text: item.text, projectIds: item.projectIds,
                doneAtCutoff: cutoffReplay.checklistStatus(item.id) == .completed,
                completedOn: completionDates.max(),
                completedInRange: completionDates.contains { range.contains($0) },
                links: FactLinkBuilder.links(stored: [], text: item.text))
        }

        let completionDatesInRange = StateReplay.completionDates(taskId: task.id, allEvents,
                                                                 knownAt: knownAt)
            .filter { range.contains($0) }

        let reopenedInRange = effective.contains {
            $0.taskId == task.id && $0.kind == .reopened && range.contains($0.effectiveDate)
        }

        let eventsInRange = effective.filter { event in
            event.taskId == task.id && range.contains(event.effectiveDate)
                && (event.kind.isStatusEvent || event.kind == .projectLinked
                    || event.kind == .projectUnlinked)
        }.map { event in
            FactEvent(id: event.id, taskId: event.taskId, scopeType: event.scopeType,
                      scopeId: event.scopeId, kind: event.kind, toStatus: event.toStatus,
                      effectiveDate: event.effectiveDate)
        }

        let activitySourceIds = rangeActivities.filter { $0.taskId == task.id }
            .map { FactSource.activityId($0.id) }

        let taskLinks = FactLinkBuilder.links(
            stored: try repo.links(ownerType: .task, ownerId: task.id)
                .filter { $0.createdAt <= knownAt }.map(\.url),
            text: task.title)

        return FactTask(id: task.id, title: task.title, trackingMode: task.projectTrackingMode,
                        statusAtStart: startReplay.taskStatus(task.id), statusAtCutoff: cutoffReplay.taskStatus(task.id),
                        projectIds: projectIds, projectStatuses: projectStatuses, dueOn: task.dueOn,
                        firstStartedOn: StateReplay.firstStartedOn(taskId: task.id, allEvents, knownAt: knownAt),
                        completionDatesInRange: completionDatesInRange, reopenedInRange: reopenedInRange,
                        eventsInRange: eventsInRange, checklist: checklist, activitySourceIds: activitySourceIds,
                        links: taskLinks)
    }

    private func makeSources(range: DateRange, rangeActivities: [Activity],
                             knownAt: Date) throws -> (sources: [FactSource], collected: [ImportedActivityRecord]) {
        var sources: [FactSource] = []
        var collected: [ImportedActivityRecord] = []
        let protected = try TaskDisclosurePolicy(repo: repo).protectedTaskIDs()

        for activity in rangeActivities {
            let urls = try repo.links(ownerType: .activity, ownerId: activity.id)
                .filter { $0.createdAt <= knownAt }.map(\.url)
            sources.append(FactSource(id: FactSource.activityId(activity.id), kind: .activity,
                                      revision: activity.revision, recordedAt: activity.recordedAt,
                                      workDate: activity.workDate, taskId: activity.taskId,
                                      projectIds: activity.projectIds, text: activity.body,
                                      sourceUrls: urls, urlBodyFetched: false,
                                      links: FactLinkBuilder.links(stored: urls, text: activity.body)))
        }

        for memo in try repo.memos(in: range, includingImported: true).filter({ $0.recordedAt <= knownAt }) {
            let urls = try repo.links(ownerType: .memo, ownerId: memo.id)
                .filter { $0.createdAt <= knownAt }.map(\.url)
            let imported = try repo.importedActivityRecord(id: memo.id)
            if let imported { collected.append(imported) }
            let kind: FactSourceKind = imported.flatMap { FactSourceKind(rawValue: $0.source.rawValue) } ?? .memo
            let extra = imported.map { [$0.sourceURL] } ?? []
            sources.append(FactSource(id: FactSource.memoId(memo.id), kind: kind,
                                      revision: memo.revision, recordedAt: memo.recordedAt,
                                      workDate: memo.workDate, taskId: nil, projectIds: memo.projectIds,
                                      text: memo.body, sourceUrls: urls, urlBodyFetched: false,
                                      links: FactLinkBuilder.links(stored: urls, text: memo.body, extra: extra)))
        }

        let supplements = try repo.supplements(overlapping: range)
            .filter { $0.recordedAt <= knownAt && $0.outcome == .answered && !protected.contains($0.taskId) }
        for supplement in supplements {
            let text = "Q: \(supplement.question)\nA: \(supplement.answer ?? "")"
            sources.append(FactSource(id: FactSource.supplementId(supplement.id), kind: .supplement,
                                      revision: 1, recordedAt: supplement.recordedAt, workDate: nil,
                                      applies: supplement.applies, taskId: supplement.taskId,
                                      projectIds: [], text: text, sourceUrls: [], urlBodyFetched: false,
                                      links: FactLinkBuilder.links(stored: [], text: text)))
        }

        sources.sort { lhs, rhs in
            let lhsDate = lhs.workDate ?? lhs.applies?.start ?? Self.earliest
            let rhsDate = rhs.workDate ?? rhs.applies?.start ?? Self.earliest
            if lhsDate != rhsDate { return lhsDate < rhsDate }
            if lhs.recordedAt != rhs.recordedAt { return lhs.recordedAt < rhs.recordedAt }
            return lhs.id < rhs.id
        }
        collected.sort { ($0.occurredAt, $0.id) < ($1.occurredAt, $1.id) }
        return (sources, collected)
    }
}
