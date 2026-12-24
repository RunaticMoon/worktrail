import Foundation
import XCTest
@testable import WorkLogCore

/// 보고서 사실 데이터가 업무·체크리스트·근거·이슈별 링크와 체크리스트 완료 시점을 담는지 확인한다.
/// 모두 가짜 URL만 쓴다.
final class ReportLinkFactsTests: XCTestCase {
    private let calendar = WorkCalendar()
    private let monday = WorkDate("2026-10-12")!
    private let workDay = WorkDate("2026-10-07")!

    private func now() -> Date {
        calendar.startOfDay(WorkDate("2026-10-12")!).addingTimeInterval(10 * 3_600)
    }

    private func builder(_ repo: WorkRepository) -> ReportFactsBuilder {
        let periods = Periods(calendar: repo.calendar)
        return ReportFactsBuilder(repo: repo, periods: periods,
                                  planService: WeekPlanService(repo: repo, periods: periods))
    }

    private func connection(_ source: ActivitySource) -> ActivityConnection {
        var value = ActivityConnection(source: source)
        value.baseURL = source == .github ? "https://git.example.test" : "https://jira.example.test"
        value.account = "fixture"
        return value
    }

    // MARK: - 링크

    func testLinkKindsFollowRulesAndDoNotTreatLookalikeDomainsAsAgit() {
        XCTAssertEqual(FactLinkKind.name(for: "https://agit.in/team/repo"), "agit")
        XCTAssertEqual(FactLinkKind.name(for: "https://team.agit.in/repo"), "agit")
        XCTAssertEqual(FactLinkKind.name(for: "https://AGIT.IN./repo"), "agit")
        XCTAssertNotEqual(FactLinkKind.name(for: "https://notagit.in/repo"), "agit")
        XCTAssertNotEqual(FactLinkKind.name(for: "https://agit.in.example.com/repo"), "agit")
        XCTAssertEqual(FactLinkKind.name(for: "https://git.example.test/org/repo/pull/7"), "pr")
        XCTAssertEqual(FactLinkKind.name(for: "https://jira.example.test/browse/PAY-12"), "jira")
        XCTAssertEqual(FactLinkKind.name(for: "https://www.notion.example/page"), "notion")
        XCTAssertEqual(FactLinkKind.name(for: "not a url"), "link")
    }

    func testFactsCarryLinksPerOwnerAndIncludeBodyURLsWithoutDuplicates() throws {
        let now = now()
        let repo = try WorkRepository.inMemory(clock: FixedClock(now), ids: SequentialIDGenerator())
        let tasks = TaskService(repo: repo)
        let task = try tasks.createTask(
            title: "결제 이관 https://example.invalid/task/1",
            initialStatus: .inProgress, workDate: workDay, projectNames: ["결제"],
            checklist: ["문서 https://example.invalid/check/1 https://example.invalid/check/1"],
            links: ["https://agit.in/team/repo/1", "https://notagit.in/x",
                    "https://agit.in.example.com/y", "https://example.invalid/task/1"])
        _ = try tasks.addActivity(
            taskId: task.id,
            body: "PR https://git.example.test/org/repo/pull/7 https://example.invalid/activity/1",
            workDate: workDay,
            links: ["https://jira.example.test/browse/PAY-12"])
        let memo = try tasks.captureMemo(
            body: "메모 https://docs.example.invalid/page https://agit.in/team/repo/1",
            workDate: workDay)
        try repo.upsertMemoTaskLink(MemoTaskLink(
            id: "memo-link", memoId: memo.id, taskId: task.id, status: .accepted,
            reason: "fixture", sourceRevision: memo.revision, createdAt: now, decidedAt: now))

        let occurredAt = calendar.startOfDay(workDay).addingTimeInterval(10 * 3_600)
        try repo.importActivities([
            ImportedActivity(
                id: "pr-1", occurredAt: occurredAt, title: "결제 이관", detail: "merged",
                url: "https://git.example.test/org/repo/pull/7",
                display: ActivityDisplayMetadata(kind: .githubPullRequest, repository: "org/repo",
                                                 title: "결제 이관", number: 7, action: "merged",
                                                 authoredByMe: true))
        ], connection: connection(.github))
        try repo.importActivities([
            ImportedActivity(
                id: "jira-1", occurredAt: occurredAt.addingTimeInterval(60), title: "결제 이관",
                detail: "진행 중 → 완료", url: "https://jira.example.test/browse/PAY-12",
                display: ActivityDisplayMetadata(kind: .jiraTransition, title: "결제 이관",
                                                 issueKey: "PAY-12", statusFrom: "진행 중",
                                                 statusTo: "완료", statusCategory: "done"))
        ], connection: connection(.jira))

        let facts = try builder(repo).submissionFacts(reportDate: monday, knownAt: now)

        let factTask = try XCTUnwrap(facts.task(task.id))
        let taskLinks = Dictionary(uniqueKeysWithValues: factTask.links.map { ($0.url, $0.kind) })
        XCTAssertEqual(taskLinks, [
            "https://agit.in/team/repo/1": "agit",
            "https://notagit.in/x": "notagit",
            "https://agit.in.example.com/y": "link",
            "https://example.invalid/task/1": "example",
        ])
        XCTAssertEqual(factTask.links.count, Set(factTask.links.map(\.url)).count)

        let checklist = try XCTUnwrap(factTask.checklist.first)
        XCTAssertEqual(checklist.links, [FactLink(url: "https://example.invalid/check/1", kind: "example")])

        let activity = try XCTUnwrap(facts.sources.first { $0.id == factTask.activitySourceIds.first })
        let activityLinks = Dictionary(uniqueKeysWithValues: activity.links.map { ($0.url, $0.kind) })
        XCTAssertEqual(activityLinks, [
            "https://jira.example.test/browse/PAY-12": "jira",
            "https://git.example.test/org/repo/pull/7": "pr",
            "https://example.invalid/activity/1": "example",
        ])
        XCTAssertEqual(activity.links.count, Set(activity.links.map(\.url)).count)

        let memoSource = try XCTUnwrap(facts.sources.first { $0.id == FactSource.memoId(memo.id) })
        XCTAssertEqual(Set(memoSource.links.map(\.url)), [
            "https://docs.example.invalid/page", "https://agit.in/team/repo/1",
        ])
        XCTAssertEqual(memoSource.links.count, Set(memoSource.links.map(\.url)).count)
        XCTAssertEqual(memoSource.links.first { $0.url.hasPrefix("https://docs.") }?.kind, "docs")

        let issues = facts.issues ?? []
        let prIssue = try XCTUnwrap(issues.first { $0.source == .github && $0.label == "repo#7" })
        XCTAssertEqual(prIssue.links, [FactLink(url: "https://git.example.test/org/repo/pull/7", kind: "pr")])
        XCTAssertEqual(prIssue.taskIds, [task.id])
        let jiraIssue = try XCTUnwrap(issues.first { $0.source == .jira && $0.label == "PAY-12" })
        XCTAssertEqual(jiraIssue.links, [FactLink(url: "https://jira.example.test/browse/PAY-12", kind: "jira")])
        XCTAssertEqual(jiraIssue.taskIds, [task.id])
    }

    func testMergedIssueCarriesJiraAndPullRequestURLsOnce() throws {
        let now = now()
        let repo = try WorkRepository.inMemory(clock: FixedClock(now), ids: SequentialIDGenerator())
        let occurredAt = calendar.startOfDay(workDay).addingTimeInterval(10 * 3_600)
        try repo.importActivities([
            ImportedActivity(
                id: "jira-9", occurredAt: occurredAt, title: "PAY-9 처리", detail: "진행 중 → 완료",
                url: "https://jira.example.test/browse/PAY-9",
                display: ActivityDisplayMetadata(kind: .jiraTransition, title: "PAY-9 처리",
                                                 issueKey: "PAY-9", statusFrom: "진행 중",
                                                 statusTo: "완료", statusCategory: "done"))
        ], connection: connection(.jira))
        for (id, action) in [("pr-open", "opened"), ("pr-merge", "merged")] {
            try repo.importActivities([
                ImportedActivity(
                    id: id, occurredAt: occurredAt.addingTimeInterval(60), title: "PAY-9 처리",
                    detail: action, url: "https://git.example.test/org/repo/pull/5",
                    display: ActivityDisplayMetadata(kind: .githubPullRequest, repository: "org/repo",
                                                     title: "PAY-9 처리", number: 5, action: action,
                                                     authoredByMe: true))
            ], connection: connection(.github))
        }

        let facts = try builder(repo).submissionFacts(reportDate: monday, knownAt: now)
        let issue = try XCTUnwrap(facts.issues?.first)
        XCTAssertEqual(facts.issues?.count, 1)
        XCTAssertEqual(issue.links, [
            FactLink(url: "https://jira.example.test/browse/PAY-9", kind: "jira"),
            FactLink(url: "https://git.example.test/org/repo/pull/5", kind: "pr"),
        ])
    }

    // MARK: - 체크리스트 완료 시점

    func testChecklistCompletionDistinguishesInRangeFromBeforeRange() throws {
        let now = now()
        let repo = try WorkRepository.inMemory(clock: FixedClock(now), ids: SequentialIDGenerator())
        let tasks = TaskService(repo: repo)
        let task = try tasks.createTask(
            title: "문서 정리", initialStatus: .planned, workDate: WorkDate("2026-09-25")!,
            checklist: ["기간 내 완료", "이전 완료", "미완료"])
        let items = try repo.checklistItems(taskId: task.id)
        try tasks.setChecklistItem(itemId: items[0].id, done: true, workDate: WorkDate("2026-09-30")!)
        try tasks.setChecklistItem(itemId: items[1].id, done: true, workDate: WorkDate("2026-09-25")!)

        let facts = try builder(repo).submissionFacts(reportDate: WorkDate("2026-10-05")!, knownAt: now)
        let checklist = try XCTUnwrap(facts.task(task.id)?.checklist)
        let byText = Dictionary(uniqueKeysWithValues: checklist.map { ($0.text, $0) })

        let inRange = try XCTUnwrap(byText["기간 내 완료"])
        XCTAssertTrue(inRange.doneAtCutoff)
        XCTAssertEqual(inRange.completedOn, WorkDate("2026-09-30")!)
        XCTAssertTrue(inRange.completedInRange)

        let beforeRange = try XCTUnwrap(byText["이전 완료"])
        XCTAssertTrue(beforeRange.doneAtCutoff)
        XCTAssertEqual(beforeRange.completedOn, WorkDate("2026-09-25")!)
        XCTAssertFalse(beforeRange.completedInRange)

        let incomplete = try XCTUnwrap(byText["미완료"])
        XCTAssertFalse(incomplete.doneAtCutoff)
        XCTAssertNil(incomplete.completedOn)
        XCTAssertFalse(incomplete.completedInRange)
    }

    // MARK: - 이전 저장 데이터 호환

    func testLegacyFactsWithoutNewFieldsStillDecodeWithoutGuessingCompletion() throws {
        let now = now()
        let repo = try WorkRepository.inMemory(clock: FixedClock(now), ids: SequentialIDGenerator())
        let tasks = TaskService(repo: repo)
        let task = try tasks.createTask(
            title: "이전 보고서", initialStatus: .completed, workDate: WorkDate("2026-09-25")!,
            checklist: ["예전 항목"], links: ["https://agit.in/team/repo/1"])
        let item = try XCTUnwrap(try repo.checklistItems(taskId: task.id).first)
        try tasks.setChecklistItem(itemId: item.id, done: true, workDate: WorkDate("2026-09-26")!)
        _ = try tasks.captureMemo(body: "근거 https://example.invalid/memo/1", workDate: WorkDate("2026-09-26")!)

        let current = try builder(repo).submissionFacts(reportDate: WorkDate("2026-09-28")!, knownAt: now)
        let json = try StableJSON.string(current)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let legacy = try JSONSerialization.data(withJSONObject: removingLinkFields(object))

        let decoded = try StableJSON.decode(ReportFacts.self, from: legacy)
        let decodedTask = try XCTUnwrap(decoded.task(task.id))
        XCTAssertTrue(decodedTask.links.isEmpty)
        let decodedItem = try XCTUnwrap(decodedTask.checklist.first)
        XCTAssertTrue(decodedItem.doneAtCutoff)
        XCTAssertNil(decodedItem.completedOn)
        XCTAssertFalse(decodedItem.completedInRange)
        XCTAssertTrue(decodedItem.links.isEmpty)
        XCTAssertTrue(decoded.sources.allSatisfy { $0.links.isEmpty })
    }

    private func removingLinkFields(_ value: Any) -> Any {
        if var dictionary = value as? [String: Any] {
            for key in ["links", "completedOn", "completedInRange"] {
                dictionary.removeValue(forKey: key)
            }
            return dictionary.mapValues(removingLinkFields)
        }
        if let array = value as? [Any] {
            return array.map(removingLinkFields)
        }
        return value
    }
}
