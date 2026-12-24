import Foundation
import XCTest
@testable import WorkLogCore

/// 제출용 주간보고의 작업→세부작업 구조, 링크, 상태, 중복 표기 정리, 이전 저장본 호환을 확인한다.
/// 모두 가짜 URL과 가짜 데이터만 쓴다.
final class SubmissionStructureTests: XCTestCase {
    private func wd(_ iso: String) -> WorkDate {
        guard let date = WorkDate(iso) else { fatalError("invalid date \(iso)") }
        return date
    }

    private func range(_ start: String, _ endExclusive: String) -> DateRange {
        DateRange(start: wd(start), endExclusive: wd(endExclusive))
    }

    private let jiraURL = "https://jira.example.test/browse/PAY-12"
    private let pr217 = "https://git.example.test/org/repo/pull/217"
    private let pr218 = "https://git.example.test/org/repo/pull/218"

    private func makeTask(
        _ id: String,
        title: String,
        status: TaskStatus?,
        projectIds: [String] = [],
        completionDates: [WorkDate] = [],
        checklist: [FactChecklistItem] = [],
        activitySourceIds: [String] = [],
        links: [FactLink] = []
    ) -> FactTask {
        FactTask(id: id, title: title, trackingMode: .shared, statusAtStart: nil,
                 statusAtCutoff: status, projectIds: projectIds, projectStatuses: [:],
                 dueOn: nil, firstStartedOn: nil, completionDatesInRange: completionDates,
                 reopenedInRange: false, eventsInRange: [], checklist: checklist,
                 activitySourceIds: activitySourceIds, links: links)
    }

    private func makeChecklist(
        _ id: String,
        _ text: String,
        done: Bool,
        completedInRange: Bool,
        links: [FactLink] = []
    ) -> FactChecklistItem {
        FactChecklistItem(id: id, text: text, projectIds: [], doneAtCutoff: done,
                          completedOn: completedInRange ? wd("2026-09-30") : nil,
                          completedInRange: completedInRange, links: links)
    }

    private func makeIssue(
        _ id: String,
        source: FactSourceKind = .github,
        label: String,
        title: String,
        category: SubmissionCategory?,
        taskIds: [String] = [],
        evidenceIds: [String] = [],
        projectIds: [String] = [],
        links: [FactLink] = []
    ) -> FactIssue {
        FactIssue(id: id, source: source, label: label, title: title, category: category,
                  detail: "가짜 변화", projectIds: projectIds, taskIds: taskIds,
                  evidenceIds: evidenceIds, links: links)
    }

    private func makeFacts(
        tasks: [FactTask],
        sources: [FactSource] = [],
        plans: [FactPlanItem] = [],
        issues: [FactIssue] = [],
        projects: [FactProject] = []
    ) -> ReportFacts {
        ReportFacts(
            family: .submission, periodType: .weekly, timezone: "Asia/Seoul",
            generatedAt: Date(timeIntervalSince1970: 0),
            range: range("2026-09-28", "2026-10-05"),
            statusCutoff: Date(timeIntervalSince1970: 0),
            knownAt: Date(timeIntervalSince1970: 0),
            planRange: range("2026-10-05", "2026-10-12"),
            projects: projects, tasks: tasks, sources: sources,
            confirmedPlans: plans, metrics: ReportMetrics(),
            issues: issues.isEmpty ? nil : issues)
    }

    private func allItems(_ draft: SubmissionDraft) -> [SubmissionItem] {
        draft.groups.flatMap(\.items)
    }

    // MARK: - 출력 형식

    func testTaskAndSubtaskLinesFollowContextFormatExactly() {
        let task = makeTask(
            "t1", title: "jackson3 이관", status: .completed,
            completionDates: [wd("2026-09-30")],
            checklist: [makeChecklist("c1", "jackson2 다리 제거", done: true, completedInRange: true,
                                      links: [FactLink(url: pr218)])])
        let issue = makeIssue(
            "issue:pay", source: .jira, label: "PAY-12", title: "jackson3 이관",
            category: .completed, taskIds: ["t1"], evidenceIds: ["memo:j1"],
            links: [FactLink(url: jiraURL), FactLink(url: pr217)])
        let facts = makeFacts(tasks: [task], issues: [issue])

        let draft = SubmissionComposer.compose(facts)
        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        완료 jackson3 이관 [jira](\(jiraURL)) [pr](\(pr217))
          ㄴ 완료 jackson2 다리 제거 [pr](\(pr218))
        """)

        let item = allItems(draft)[0]
        XCTAssertEqual(item.links.map(\.url), [jiraURL, pr217])
        XCTAssertEqual(item.evidenceIds, ["memo:j1"])
        XCTAssertEqual(item.subitems.count, 1)
        XCTAssertEqual(item.subitems[0].category, .completed)
        XCTAssertEqual(item.subitems[0].links, [FactLink(url: pr218)])
    }

    func testEachLineKeepsItsOwnStatusAndEvidence() {
        let task = makeTask(
            "t1", title: "결제 이관", status: .inProgress,
            checklist: [makeChecklist("c1", "문서 정리", done: true, completedInRange: true)])
        let issue = makeIssue(
            "issue:pay", source: .jira, label: "PAY-12", title: "결제 재시도",
            category: .completed, taskIds: ["t1"], evidenceIds: ["memo:j1"],
            links: [FactLink(url: jiraURL)])
        let facts = makeFacts(tasks: [task], issues: [issue])

        let draft = SubmissionComposer.compose(facts)
        let item = allItems(draft)[0]
        XCTAssertEqual(item.category, .inProgress)
        XCTAssertEqual(item.text, "결제 이관")
        XCTAssertEqual(item.subitems.map(\.category), [.completed, .completed])
        XCTAssertEqual(item.subitems.map(\.text), ["문서 정리", "결제 재시도"])
        XCTAssertEqual(item.subitems[1].evidenceIds, ["memo:j1"])
        XCTAssertEqual(item.evidenceIds, ["memo:j1"])
        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        진행 결제 이관
          ㄴ 완료 문서 정리
          ㄴ 완료 결제 재시도 [jira](\(jiraURL))
        """)
    }

    // MARK: - 체크리스트와 PR·이슈 합치기

    func testChecklistAndLinkedIssueWithSamePullRequestMergeIntoOneLine() {
        let task = makeTask(
            "t1", title: "결제 이관", status: .inProgress,
            checklist: [makeChecklist("c1", "다리 제거 \(pr218)", done: true, completedInRange: true,
                                      links: [FactLink(url: pr218)])])
        let issue = makeIssue(
            "issue:pr", label: "repo#218", title: "다리 제거", category: .completed,
            taskIds: ["t1"], evidenceIds: ["memo:p1"], links: [FactLink(url: pr218)])
        let facts = makeFacts(tasks: [task], issues: [issue])

        let draft = SubmissionComposer.compose(facts)
        let item = allItems(draft)[0]
        XCTAssertEqual(item.subitems.count, 1, "같은 PR이 체크리스트에 적혀 있으면 한 줄로 합친다")
        XCTAssertEqual(item.subitems[0].category, .completed)
        XCTAssertEqual(item.subitems[0].text, "다리 제거")
        XCTAssertEqual(item.subitems[0].links, [FactLink(url: pr218)])
        XCTAssertEqual(item.subitems[0].evidenceIds, ["memo:p1"])
        XCTAssertEqual(item.evidenceIds, ["memo:p1"])
        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        진행 결제 이관
          ㄴ 완료 다리 제거 [pr](\(pr218))
        """)
    }

    func testChecklistAndIssueMentionedByLabelMergeIntoOneLine() {
        let task = makeTask(
            "t1", title: "결제 이관", status: .inProgress,
            checklist: [makeChecklist("c1", "다리 제거 repo#218", done: true, completedInRange: true)])
        let issue = makeIssue(
            "issue:pr", label: "repo#218", title: "다리 제거", category: .completed,
            taskIds: ["t1"], evidenceIds: ["memo:p1"], links: [FactLink(url: pr218)])
        let draft = SubmissionComposer.compose(makeFacts(tasks: [task], issues: [issue]))
        let subitems = allItems(draft)[0].subitems
        XCTAssertEqual(subitems.count, 1)
        XCTAssertEqual(subitems[0].text, "다리 제거")
        XCTAssertEqual(subitems[0].links, [FactLink(url: pr218)])
    }

    // MARK: - 체크리스트 완료 시점과 예정 계획

    func testOnlyChecklistCompletedInRangeAppearsAndPlannedIncompleteGoesUnderPlannedLine() {
        let task = makeTask(
            "t1", title: "이관 작업", status: .inProgress,
            checklist: [
                makeChecklist("done", "이번 주 완료", done: true, completedInRange: true),
                makeChecklist("old", "지난주에 끝남", done: true, completedInRange: false),
                makeChecklist("open", "이번 주 예정", done: false, completedInRange: false),
            ])
        let plans = [
            FactPlanItem(planItemIds: ["p1"], taskId: "t1", scopeType: .checklistItem,
                         scopeId: "open", labels: [])
        ]
        let draft = SubmissionComposer.compose(makeFacts(tasks: [task], plans: plans))

        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        진행 이관 작업
          ㄴ 완료 이번 주 완료
        예정 이관 작업
          ㄴ 예정 이번 주 예정
        """)
        let items = allItems(draft)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[1].planItemIds, ["p1"])
        XCTAssertEqual(items[1].subitems[0].planItemIds, ["p1"])
        XCTAssertFalse(SubmissionValidator.hasErrors(SubmissionValidator.validate(draft, facts: makeFacts(tasks: [task], plans: plans))))
    }

    func testPlannedTaskWithChecklistShowsChecklistUnderPlannedLine() {
        let task = makeTask("t1", title: "문서 정리", status: .planned,
                            checklist: [makeChecklist("c1", "체크 항목 정리", done: false, completedInRange: false)])
        let plans = [FactPlanItem(planItemIds: ["pa"], taskId: "t1", scopeType: .checklistItem,
                                  scopeId: "c1", labels: [])]
        let draft = SubmissionComposer.compose(makeFacts(tasks: [task], plans: plans))
        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        예정 문서 정리
          ㄴ 예정 체크 항목 정리
        """)
        XCTAssertEqual(allItems(draft)[0].planItemIds, ["pa"])
    }

    // MARK: - 중복 표기 제거와 링크 없음

    func testDuplicateTokensAreRemovedOnlyWhenTheLineHasLinks() {
        let linked = makeTask(
            "t1", title: "PAY-12 repo#217 재시도", status: .inProgress,
            links: [FactLink(url: jiraURL), FactLink(url: pr217)])
        let unlinked = makeTask("t2", title: "PAY-12 repo#217 재시도", status: .inProgress)
        let draft = SubmissionComposer.compose(makeFacts(tasks: [linked, unlinked]))
        let items = allItems(draft)
        XCTAssertEqual(items[0].text, "재시도")
        XCTAssertEqual(items[0].links.map(\.url), [jiraURL, pr217])
        XCTAssertEqual(items[1].text, "PAY-12 repo#217 재시도")
        XCTAssertTrue(items[1].links.isEmpty)
        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        진행 재시도 [jira](\(jiraURL)) [pr](\(pr217))
        진행 PAY-12 repo#217 재시도
        """)
    }

    func testStandaloneIssueCleansLabelOnlyWhenItHasALink() {
        let linked = makeIssue("i1", label: "web#3", title: "로그인 개선", category: .completed,
                               evidenceIds: ["memo:a"], links: [FactLink(url: pr217)])
        let unlinked = makeIssue("i2", source: .jira, label: "PAY-12", title: "재시도",
                                 category: .inProgress, evidenceIds: ["memo:b"])
        let draft = SubmissionComposer.compose(makeFacts(tasks: [], issues: [linked, unlinked]))
        let items = allItems(draft)
        XCTAssertEqual(items.map(\.text), ["로그인 개선", "PAY-12 재시도"])
        XCTAssertEqual(items[0].links, [FactLink(url: pr217)])
        XCTAssertTrue(items[1].links.isEmpty)
        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        완료 로그인 개선 [pr](\(pr217))
        진행 PAY-12 재시도
        """)
    }

    func testRepeatedSameKindLinksAreListedAndSameURLAppearsOncePerLine() {
        let task = makeTask(
            "t1", title: "여러 PR", status: .inProgress,
            links: [FactLink(url: pr217), FactLink(url: pr218), FactLink(url: pr217)])
        let draft = SubmissionComposer.compose(makeFacts(tasks: [task]))
        XCTAssertEqual(allItems(draft)[0].links.map(\.url), [pr217, pr218])
        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        진행 여러 PR [pr](\(pr217)) [pr](\(pr218))
        """)
    }

    // MARK: - 마크다운 안전성

    func testBracketsInTitleAndParenthesesInURLKeepMarkdownLinkIntact() {
        let balanced = "https://docs.example.test/wiki/결과_(검토)"
        let unbalanced = "https://docs.example.test/wiki/결과_(검토"
        let task = makeTask("t1", title: "[WIP] 결과 (검토)", status: .inProgress,
                            links: [FactLink(url: balanced), FactLink(url: unbalanced)])
        let rendered = SubmissionComposer.render(SubmissionComposer.compose(makeFacts(tasks: [task])))
        XCTAssertEqual(rendered, """
        기타
        진행 [WIP] 결과 (검토) [docs](\(balanced)) [docs](<\(unbalanced)>)
        """)
    }

    func testBalancedParenthesesInURLSurviveExtraction() {
        let url = "https://docs.example.test/wiki/결과_(검토)"
        XCTAssertEqual(LinkExtractor.urls(in: "참고 \(url)"), [url])
        XCTAssertEqual(LinkExtractor.urls(in: "참고 (\(url))"), [url])
        XCTAssertEqual(LinkExtractor.urls(in: "참고 \(url))."), [url])
    }

    // MARK: - 연결되지 않은 PR·이슈

    func testUnlinkedIssuesRemainIndependentLines() {
        let pr = makeIssue("p1", label: "web#3", title: "로그인 개선", category: .completed,
                           evidenceIds: ["memo:p"], links: [FactLink(url: pr217)])
        let jira = makeIssue("j1", source: .jira, label: "PAY-12", title: "결제 재시도",
                             category: .inProgress, evidenceIds: ["memo:j"], links: [FactLink(url: jiraURL)])
        let draft = SubmissionComposer.compose(makeFacts(tasks: [], issues: [pr, jira]))
        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        완료 로그인 개선 [pr](\(pr217))
        진행 결제 재시도 [jira](\(jiraURL))
        """)
        XCTAssertEqual(allItems(draft).map(\.evidenceIds), [["memo:p"], ["memo:j"]])
    }

    // MARK: - 이전 저장본과 AI 경로

    func testLegacyStoredDraftWithoutLinksOrSubitemsDecodesAndRendersUnchanged() throws {
        let json = """
        {"schemaVersion":1,"jobType":"submission_weekly","groups":[{"heading":"기타","items":[{"itemId":"line-1","category":"completed","text":"배포 점검","taskIds":["t1"],"projectIds":[],"planItemIds":[],"evidenceIds":["activity:a"]}]}],"reviewNotes":[],"warnings":[]}
        """
        let draft = try StableJSON.decode(SubmissionDraft.self, from: json)
        XCTAssertEqual(SubmissionComposer.render(draft), "기타\n완료 배포 점검")
        let item = allItems(draft)[0]
        XCTAssertTrue(item.links.isEmpty)
        XCTAssertTrue(item.subitems.isEmpty)
        XCTAssertEqual(item.evidenceIds, ["activity:a"])
    }

    func testAIOutputWithoutAppOwnedStructureGetsLinksAndSubitemsBack() {
        let task = makeTask(
            "t1", title: "이관", status: .completed, completionDates: [wd("2026-09-30")],
            checklist: [makeChecklist("c1", "다리 제거", done: true, completedInRange: true,
                                      links: [FactLink(url: pr218)])],
            links: [FactLink(url: pr217)])
        let facts = makeFacts(tasks: [task])
        let seed = SubmissionComposer.compose(facts)
        var ai = seed
        ai.groups[0].items[0].text = "다듬은 문장"
        ai.groups[0].items[0].links = []
        ai.groups[0].items[0].subitems = []
        XCTAssertTrue(SubmissionAIContract.validate(draft: ai, seed: seed, facts: facts)
            .contains { $0.code == "ai_submission_binding_mismatch" })
        let restored = SubmissionComposer.restoringStructure(ai, from: seed)
        XCTAssertEqual(restored.groups[0].items[0].text, "다듬은 문장")
        XCTAssertEqual(restored.groups[0].items[0].links, seed.groups[0].items[0].links)
        XCTAssertEqual(restored.groups[0].items[0].subitems, seed.groups[0].items[0].subitems)
    }

    func testValidatorAcceptsComposedLinksAndRejectsInventedURL() {
        let task = makeTask("t1", title: "이관", status: .completed,
                            completionDates: [wd("2026-09-30")], links: [FactLink(url: pr217)])
        let facts = makeFacts(tasks: [task])
        let draft = SubmissionComposer.compose(facts)
        XCTAssertFalse(SubmissionValidator.hasErrors(SubmissionValidator.validate(draft, facts: facts)))

        var forged = draft
        forged.groups[0].items[0].links.append(FactLink(url: "https://invented.example.test/x"))
        let findings = SubmissionValidator.validate(forged, facts: facts)
        XCTAssertTrue(findings.contains { $0.code == "unknown_url" && $0.severity == .error })
    }

    // MARK: - 검토에서 재현된 결함

    func testPlannedLabelRemovesDuplicateIssueKeyAndBecomesLink() throws {
        let task = makeTask("t1", title: "PAY-12 결제 이관", status: .inProgress,
                            links: [FactLink(url: jiraURL)])
        let plans = [FactPlanItem(planItemIds: ["p1"], taskId: "t1", scopeType: .wholeTask,
                                  scopeId: nil, labels: ["PAY-12 후속 https://example.test/plan"])]
        let facts = makeFacts(tasks: [task], plans: plans)
        let draft = SubmissionComposer.compose(facts)
        let planned = try XCTUnwrap(allItems(draft).first { $0.category == .planned })
        XCTAssertEqual(planned.text, "결제 이관 — 후속")
        XCTAssertEqual(planned.links, [FactLink(url: jiraURL),
                                       FactLink(url: "https://example.test/plan", kind: "example")])
        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        진행 결제 이관 [jira](\(jiraURL))
        예정 결제 이관 — 후속 [jira](\(jiraURL)) [example](https://example.test/plan)
        """)
        XCTAssertFalse(SubmissionValidator.hasErrors(SubmissionValidator.validate(draft, facts: facts)))
    }

    func testPlannedTaskCompletedChecklistIsReportedAsProgress() {
        let task = makeTask("t1", title: "문서 정리", status: .planned,
                            checklist: [
                                makeChecklist("done", "기간 내 완료", done: true, completedInRange: true),
                                makeChecklist("open", "미완료", done: false, completedInRange: false),
                            ])
        let draft = SubmissionComposer.compose(makeFacts(tasks: [task]))
        XCTAssertEqual(SubmissionComposer.render(draft), """
        기타
        진행 문서 정리
          ㄴ 완료 기간 내 완료
        """)
        XCTAssertFalse(SubmissionValidator.hasErrors(
            SubmissionValidator.validate(draft, facts: makeFacts(tasks: [task]))))

        // 이미 완료한 체크리스트 항목의 확정 계획은 예정 줄을 만들지 않는다.
        let plans = [FactPlanItem(planItemIds: ["p1"], taskId: "t1", scopeType: .checklistItem,
                                  scopeId: "done", labels: [])]
        let withPlan = SubmissionComposer.compose(makeFacts(tasks: [task], plans: plans))
        XCTAssertEqual(SubmissionComposer.render(withPlan), """
        기타
        진행 문서 정리
          ㄴ 완료 기간 내 완료
        """)
        XCTAssertFalse(SubmissionValidator.hasErrors(
            SubmissionValidator.validate(withPlan, facts: makeFacts(tasks: [task], plans: plans))))
    }

    func testJiraLinkWithForeignQueryKeyRemovesActualIssueKey() {
        let url = "\(jiraURL)?filter=ABC-1"
        let task = makeTask("t1", title: "PAY-12 결제 이관", status: .inProgress,
                            links: [FactLink(url: url)])
        let facts = makeFacts(tasks: [task])
        let draft = SubmissionComposer.compose(facts)
        let item = allItems(draft)[0]
        XCTAssertEqual(item.text, "결제 이관")
        XCTAssertEqual(item.links.map(\.url), [url])
        XCTAssertFalse(SubmissionValidator.hasErrors(SubmissionValidator.validate(draft, facts: facts)))
    }
}
