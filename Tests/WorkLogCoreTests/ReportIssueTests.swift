import Foundation
import XCTest
@testable import WorkLogCore

/// GitHub·Jira 기록이 이슈 단위로 두 보고서에 반영되고, 개인 메모는 빠지는지 확인한다. 모두 가짜 데이터다.
final class ReportIssueTests: XCTestCase {
    private let calendar = WorkCalendar()
    private let monday = WorkDate("2026-10-12")!
    private let workDay = WorkDate("2026-10-07")!

    private func environment(_ provider: IssueScriptedProvider = IssueScriptedProvider()) throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wl-issue-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let env = try AppEnvironment.open(AppEnvironmentOptions(
            paths: AppPaths(dataRoot: root.appendingPathComponent("data"), backupRoot: root.appendingPathComponent("backup")),
            keyStore: InMemoryVaultKeyStore(), authenticator: MockDeviceAuthenticator(), pasteboard: InMemoryPasteboard(),
            aiProvider: provider, clock: FixedClock(calendar.startOfDay(monday).addingTimeInterval(36_000)),
            ids: SequentialIDGenerator()))
        try env.templates.seedDefaults()
        return env
    }

    private func connection(_ source: ActivitySource) -> ActivityConnection {
        var value = ActivityConnection(source: source)
        value.baseURL = source == .github ? "https://git.example.test" : "https://jira.example.test"
        value.account = "fixture"
        return value
    }

    private func add(_ env: AppEnvironment, _ source: ActivitySource, _ id: String, hour: Double = 10,
                     _ display: ActivityDisplayMetadata) throws {
        let url = source == .jira ? "https://jira.example.test/browse/\(display.issueKey ?? "")"
            : "https://git.example.test/\(display.repository ?? "")/pull/\(display.number ?? 0)"
        try env.repo.importActivities([ImportedActivity(id: id, occurredAt: calendar.startOfDay(workDay).addingTimeInterval(hour * 3_600),
            title: display.title ?? id, detail: "가짜 상세", url: url, display: display)], connection: connection(source))
    }

    private func issues(_ env: AppEnvironment) throws -> [FactIssue] {
        try env.factsBuilder.submissionFacts(reportDate: monday, knownAt: env.repo.clock.now()).issues ?? []
    }

    private func status(_ key: String, _ title: String, to: String, category: String? = nil) -> ActivityDisplayMetadata {
        .init(kind: .jiraTransition, title: title, issueKey: key, statusFrom: "진행 중", statusTo: to, statusCategory: category)
    }

    // MARK: - 묶기

    func testPullRequestAndPushesJoinTheirJiraIssueWithoutCompletingIt() throws {
        let env = try environment()
        try add(env, .jira, "j1", hour: 9, status("PAY-12", "결제 재시도", to: "리뷰", category: "indeterminate"))
        try add(env, .github, "p1", hour: 10, .init(kind: .githubPush, repository: "org/pay", title: "재시도 추가", action: "push", branch: "feature/retry"))
        try add(env, .github, "p2", hour: 11, .init(kind: .githubPullRequest, repository: "org/pay", title: "PAY-12 재시도 처리",
                                                    number: 7, action: "merged", branch: "feature/retry", authoredByMe: true))
        let issue = try XCTUnwrap(issues(env).first)
        XCTAssertEqual(try issues(env).count, 1, "같은 일의 이슈·PR·push는 한 줄이다")
        XCTAssertEqual(issue.label, "PAY-12")
        XCTAssertEqual(issue.text, "PAY-12 결제 재시도")
        XCTAssertEqual(issue.evidenceIds.count, 3)
        XCTAssertEqual(issue.category, .inProgress, "PR 병합만으로 Jira 이슈를 완료로 보지 않는다")
        XCTAssertTrue(issue.detail.contains("진행 중 → 리뷰")); XCTAssertTrue(issue.detail.contains("PR 병합"))
    }

    func testCategoriesFollowConfirmedFactsOnly() throws {
        let env = try environment()
        try add(env, .jira, "a", status("A-1", "완료", to: "배포됨", category: "done"))
        try add(env, .jira, "b", status("A-2", "이름으로 완료", to: "Done"))
        try add(env, .jira, "c", status("A-3", "분류 우선", to: "Done", category: "indeterminate"))
        try add(env, .jira, "d", .init(kind: .jiraCreated, title: "등록만", issueKey: "A-4"))
        try add(env, .github, "e", .init(kind: .githubPullRequest, repository: "org/r", title: "내 PR", number: 1, action: "merged", authoredByMe: true))
        try add(env, .github, "f", .init(kind: .githubPullRequest, repository: "org/r", title: "남의 PR", number: 2, action: "merged", authoredByMe: false))
        try add(env, .github, "g", .init(kind: .githubReview, repository: "org/r", title: "리뷰", number: 3, action: "submitted"))
        try add(env, .github, "h", .init(kind: .githubIssue, repository: "org/r", title: "버그", number: 4, action: "closed"))
        try add(env, .github, "i", .init(kind: .githubPullRequest, repository: "org/r", title: "버린 PR", number: 5, action: "closed", authoredByMe: true))
        try add(env, .github, "j", .init(kind: .githubPush, repository: "org/r", title: "Merge pull request #1", action: "push", branch: "main"))
        let categories = Dictionary(uniqueKeysWithValues: try issues(env).map { ($0.label, $0.category) })
        XCTAssertEqual(categories, ["A-1": .completed, "A-2": .completed, "A-3": .inProgress, "A-4": nil, "r#1": .completed,
                                    "r#2": nil, "r#3": nil, "r#4": .completed, "r#5": nil])
    }

    func testIssueKeyInTaskTitleLinksExactlyThatIssue() throws {
        let env = try environment()
        let task = try env.tasks.createTask(title: "PAY-12 재시도", initialStatus: .inProgress, workDate: workDay)
        try add(env, .jira, "a", status("PAY-1", "다른 이슈", to: "리뷰"))
        try add(env, .jira, "b", status("PAY-12", "재시도", to: "리뷰"))
        let links = Dictionary(uniqueKeysWithValues: try issues(env).map { ($0.label, $0.taskIds) })
        XCTAssertEqual(links, ["PAY-1": [], "PAY-12": [task.id]])
    }

    func testRepositoryNamedProjectIsAttachedToTheIssue() throws {
        let env = try environment()
        let project = try env.repo.createProject(name: "pay")
        try add(env, .github, "a", .init(kind: .githubPullRequest, repository: "org/pay", title: "개선", number: 1, action: "opened"))
        XCTAssertEqual(try issues(env).first?.projectIds, [project.id])
    }

    // MARK: - 제출용 주간보고

    func testSubmissionListsUnlinkedIssuesAndMergesLinkedOnesIntoTheTask() async throws {
        let env = try environment()
        let task = try env.tasks.createTask(title: "PAY-12 재시도", initialStatus: .inProgress, workDate: workDay)
        _ = try env.tasks.addActivity(taskId: task.id, body: "재시도 구현", workDate: workDay)
        try add(env, .jira, "a", status("PAY-12", "재시도", to: "완료", category: "done"))
        try add(env, .github, "b", .init(kind: .githubPullRequest, repository: "org/web", title: "로그인 개선", number: 3, action: "merged", authoredByMe: true))
        try add(env, .github, "c", .init(kind: .githubReview, repository: "org/web", title: "남의 변경", number: 4, action: "submitted", authoredByMe: false))
        _ = try env.tasks.captureMemo(body: "개인 메모 원문", workDate: workDay)

        let result = try await env.reports.generateSubmission(reportDate: monday, mode: .userRequested, useAI: false)
        guard case .created(let version) = result.outcome else { return XCTFail("\(result.outcome)") }
        let draft = try StableJSON.decode(SubmissionDraft.self, from: try XCTUnwrap(version.structuredJSON))
        let items = draft.groups.flatMap(\.items)
        XCTAssertEqual(items.count, 2)
        let taskItem = try XCTUnwrap(items.first { $0.taskIds == [task.id] })
        XCTAssertEqual(taskItem.evidenceIds.count, 2, "연결된 이슈는 업무 줄의 근거다")
        XCTAssertEqual(taskItem.category, .inProgress, "이슈가 끝나도 업무 상태를 바꾸지 않는다")
        let issueItem = try XCTUnwrap(items.first { $0.taskIds.isEmpty })
        XCTAssertEqual(issueItem.category, .completed)
        XCTAssertEqual(issueItem.text, "로그인 개선", "링크가 있으면 문장 속 repo#번호 중복 표기를 뺀다")
        XCTAssertEqual(issueItem.links, [FactLink(url: "https://git.example.test/org/web/pull/3", kind: "pr")])
        XCTAssertEqual(taskItem.links, [FactLink(url: "https://jira.example.test/browse/PAY-12", kind: "jira")],
                       "제목이 같은 Jira 이슈는 세부작업 없이 상위 줄 링크가 된다")
        XCTAssertTrue(taskItem.subitems.isEmpty)
        XCTAssertFalse(version.content.contains("개인 메모 원문"))
        XCTAssertFalse(SubmissionValidator.validate(draft, facts: result.facts).contains { $0.severity == .error })
        XCTAssertTrue(draft.reviewNotes.contains { $0.contains("PAY-12") && $0.hasPrefix("상태 확인") })
        XCTAssertTrue(draft.reviewNotes.contains { $0.contains("web#4") && $0.hasPrefix("이슈 확인") })
    }

    func testSubmissionAIKeepsIssueLinesAndNeverReceivesPrivateMemos() async throws {
        let provider = IssueScriptedProvider()
        let env = try environment(provider)
        try add(env, .github, "b", .init(kind: .githubPullRequest, repository: "org/web", title: "로그인 개선", number: 3, action: "merged", authoredByMe: true))
        _ = try env.tasks.captureMemo(body: "개인 메모 원문", workDate: workDay)
        var draft = SubmissionComposer.compose(try env.factsBuilder.submissionFacts(reportDate: monday, knownAt: env.repo.clock.now()).reportable().facts)
        draft.groups[0].items[0].text = "로그인 흐름을 개선함 (web#3)"
        provider.outputs = [try StableJSON.string(draft)]

        let result = try await env.reports.generateSubmission(reportDate: monday, mode: .userRequested, useAI: true)
        XCTAssertFalse(result.usedFallback, "\(result.findings)")
        guard case .created(let version) = result.outcome else { return XCTFail("\(result.outcome)") }
        XCTAssertTrue(version.content.contains("로그인 흐름을 개선함"))
        XCTAssertFalse(try XCTUnwrap(provider.inputs.first).payloadJSON.contains("개인 메모 원문"))
    }

    func testSubmissionAIMayNotReclassifyOrStripTheEvidenceOfAnIssue() throws {
        let env = try environment()
        try add(env, .github, "b", .init(kind: .githubPullRequest, repository: "org/web", title: "로그인 개선", number: 3, action: "opened", authoredByMe: true))
        let facts = try env.factsBuilder.submissionFacts(reportDate: monday, knownAt: env.repo.clock.now()).reportable().facts
        let seed = SubmissionComposer.compose(facts)
        var completed = seed
        completed.groups[0].items[0].category = .completed
        XCTAssertTrue(SubmissionValidator.validate(completed, facts: facts).contains { $0.code == "category_mismatch" && $0.severity == .error })
        var stripped = seed
        stripped.groups[0].items[0].evidenceIds = []
        XCTAssertTrue(SubmissionAIContract.validate(draft: stripped, seed: seed, facts: facts).contains { $0.code == "ai_submission_missing_evidence" })
        XCTAssertTrue(SubmissionValidator.validate(stripped, facts: facts).contains { $0.code == "missing_task" })
    }

    func testSubmissionAIKeepsAppOwnedLinksAndSubitemsWhenOutputOmitsThem() async throws {
        let provider = IssueScriptedProvider()
        let env = try environment(provider)
        let task = try env.tasks.createTask(
            title: "결제 이관", initialStatus: .inProgress, workDate: workDay,
            checklist: ["다리 제거 https://git.example.test/org/repo/pull/218"],
            links: ["https://git.example.test/org/repo/pull/217"])
        let checklist = try XCTUnwrap(try env.repo.checklistItems(taskId: task.id).first)
        try env.tasks.setChecklistItem(itemId: checklist.id, done: true, workDate: workDay)

        let facts = try env.factsBuilder.submissionFacts(reportDate: monday, knownAt: env.repo.clock.now())
            .reportable().facts
        let seed = SubmissionComposer.compose(facts)
        var ai = seed
        ai.groups[0].items[0].text = "다듬은 문장"
        ai.groups[0].items[0].links = []
        ai.groups[0].items[0].subitems = []
        provider.outputs = [try StableJSON.string(ai)]

        let result = try await env.reports.generateSubmission(reportDate: monday, mode: .userRequested, useAI: true)
        XCTAssertFalse(result.usedFallback, "\(result.findings)")
        guard case .created(let version) = result.outcome else { return XCTFail("\(result.outcome)") }
        XCTAssertTrue(version.content.contains(
            "다듬은 문장 [pr](https://git.example.test/org/repo/pull/217)"))
        XCTAssertTrue(version.content.contains(
            "  ㄴ 완료 다리 제거 [pr](https://git.example.test/org/repo/pull/218)"))
    }

    // MARK: - 상세 리포트

    func testPerformanceHasOneItemPerIssueAndLeavesOutUnlinkedMemos() async throws {
        let env = try environment()
        let task = try env.tasks.createTask(title: "업무", initialStatus: .inProgress, workDate: workDay)
        let linked = try env.tasks.captureMemo(body: "업무에 연결한 메모", workDate: workDay)
        try env.repo.upsertMemoTaskLink(.init(id: "link", memoId: linked.id, taskId: task.id, status: .accepted, reason: "사용자 승인",
            sourceRevision: linked.revision, createdAt: env.repo.clock.now(), decidedAt: env.repo.clock.now()))
        _ = try env.tasks.captureMemo(body: "개인 메모 원문", workDate: workDay)
        try add(env, .github, "a", hour: 9, .init(kind: .githubPullRequest, repository: "org/web", title: "로그인 개선", number: 3, action: "opened"))
        try add(env, .github, "b", hour: 10, .init(kind: .githubPullRequest, repository: "org/web", title: "로그인 개선", number: 3, action: "merged"))

        let result = try await env.reports.generatePerformance(periodType: .weekly, containing: workDay, mode: .userRequested, useAI: false)
        guard case .created(let version) = result.outcome else { return XCTFail("\(result.outcome)") }
        XCTAssertFalse(version.content.contains("개인 메모 원문"))
        XCTAssertTrue(version.content.contains("업무에 연결한 메모"), "업무에 연결한 메모는 근거로 남는다")
        XCTAssertTrue(version.warnings.contains { $0.contains("메모 1건은 보고서에 넣지 않았습니다") })
        let draft = try StableJSON.decode(PerformanceDraft.self, from: try XCTUnwrap(version.structuredJSON))
        let section = try XCTUnwrap(draft.sections.first { $0.heading == PerformanceComposer.issueHeading })
        XCTAssertEqual(section.items.count, 1)
        XCTAssertEqual(section.items[0].evidenceIds.count, 2)
        XCTAssertFalse(PerformanceValidator.hasErrors(PerformanceValidator.validate(draft, facts: result.facts)))
    }

    func testIssueOmittedByTheAIIsAddedBack() async throws {
        let provider = IssueScriptedProvider()
        let env = try environment(provider)
        let task = try env.tasks.createTask(title: "업무", initialStatus: .inProgress, workDate: workDay)
        let activity = try env.tasks.addActivity(taskId: task.id, body: "구현함", workDate: workDay)
        try add(env, .github, "a", .init(kind: .githubPullRequest, repository: "org/web", title: "로그인 개선", number: 3, action: "merged"))
        provider.outputs = [try StableJSON.string(PerformanceDraft(periodType: .weekly, title: "주간", sections: [
            PerformanceSection(heading: "업무", projectIds: [], items: [
                PerformanceItem(itemId: "item-1", taskIds: [task.id], projectIds: [], kind: .activity, text: "구현했다.",
                                evidenceIds: ["activity:\(activity.id)"])])]))]
        let result = try await env.reports.generatePerformance(periodType: .weekly, containing: workDay, mode: .userRequested, useAI: true)
        XCTAssertFalse(result.usedFallback, "\(result.findings)")
        guard case .created(let version) = result.outcome else { return XCTFail("\(result.outcome)") }
        XCTAssertTrue(version.content.contains("구현했다."))
        XCTAssertTrue(version.content.contains("로그인 개선 (web#3)"), "AI가 뺀 이슈를 앱이 계산한 줄로 채운다")
    }

    func testOnlyPrivateMemosMeansNoAICall() async throws {
        let provider = IssueScriptedProvider()
        let env = try environment(provider)
        _ = try env.tasks.captureMemo(body: "개인 메모 원문", workDate: workDay)
        let result = try await env.reports.generatePerformance(periodType: .weekly, containing: workDay, mode: .userRequested, useAI: true)
        XCTAssertTrue(provider.inputs.isEmpty)
        guard case .created(let version) = result.outcome else { return XCTFail("\(result.outcome)") }
        XCTAssertFalse(version.content.contains("개인 메모 원문"))
    }

    // MARK: - 원본 변경 감지

    func testIssueGroupingDoesNotChangeTheSourceDigest() throws {
        let env = try environment()
        _ = try env.repo.createProject(name: "web")
        try add(env, .github, "a", .init(kind: .githubPullRequest, repository: "org/web", title: "로그인 개선", number: 3, action: "merged"))
        let facts = try env.factsBuilder.submissionFacts(reportDate: monday, knownAt: env.repo.clock.now())
        XCTAssertFalse(facts.projects.isEmpty)
        var previousVersion = facts
        previousVersion.issues = nil; previousVersion.projects = []
        XCTAssertEqual(try ReportFactsBuilder.digest(facts), try ReportFactsBuilder.digest(previousVersion),
                       "업데이트만으로 기존 보고서가 '원본 변경'으로 표시되지 않는다")
    }

    // MARK: - 저장 형식

    func testMigrationKeepsImportedRecordsAndAcceptsSessionRecords() throws {
        let db = try SQLiteDatabase(path: ":memory:")
        try Migrator.migrate(db, migrations: WorkSchema.migrations.filter { $0.version <= 14 })
        try db.run("INSERT INTO memo (id, body, work_date, recorded_at) VALUES (?, ?, ?, ?)",
                   ["m1", "기존 수집 기록", "2026-10-07", "2026-10-07T00:00:00.000Z"])
        try db.run("""
            INSERT INTO imported_activity (connection_key, external_id, source, memo_id, occurred_at, fetched_at, source_url, display_json)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """, ["key", "e1", "github", "m1", "2026-10-07T00:00:00.000Z", "2026-10-07T00:00:00.000Z", "https://git.example.test/x", #"{"changedFields":[],"kind":"githubPush"}"#])
        let repo = try WorkRepository(db: db, clock: FixedClock(calendar.startOfDay(monday)), ids: SequentialIDGenerator())
        let record = try XCTUnwrap(repo.importedActivityRecord(id: "m1"))
        XCTAssertEqual(record.source, .github); XCTAssertEqual(record.sourceURL, "https://git.example.test/x")
        XCTAssertEqual(record.display.kind, .githubPush)
        try repo.importAgentDigest(folder: "app", title: "정리", body: "본문", workDate: workDay, occurredAt: calendar.startOfDay(workDay))
        XCTAssertEqual(try repo.importedActivityRecords(on: workDay).filter { $0.source == .agent }.count, 1)
        XCTAssertTrue(try db.integrityCheck())
    }

    func testLaterSyncFillsTitlesWithoutTouchingEditedText() throws {
        let env = try environment()
        let sparse = ActivityDisplayMetadata(kind: .githubPullRequest, repository: "org/web", number: 3, action: "closed")
        try add(env, .github, "a", sparse)
        let id = try XCTUnwrap(env.repo.importedActivityRecords(on: workDay).first).id
        XCTAssertTrue(try env.repo.importedActivityIDsWithTitle(connection: connection(.github)).isEmpty)
        _ = try env.repo.updateMemoBody(id: id, body: "내가 고친 글", workDate: workDay)
        var full = sparse; full.title = "로그인 개선"; full.action = "merged"; full.authoredByMe = true
        try add(env, .github, "a", full)
        let record = try XCTUnwrap(env.repo.importedActivityRecord(id: id))
        XCTAssertEqual(record.display.title, "로그인 개선"); XCTAssertEqual(record.display.action, "merged")
        XCTAssertEqual(record.memo.body, "내가 고친 글")
        XCTAssertEqual(try env.repo.importedActivityIDsWithTitle(connection: connection(.github)), ["a"])
    }
}

final class IssueScriptedProvider: AIProvider, @unchecked Sendable {
    var outputs: [String] = []
    private(set) var inputs: [AIJobInput] = []
    func checkCapabilities() async -> AICapabilities { AICapabilities(installed: true, protocolCompatible: true) }
    func getAccountStatus() async throws -> AIAccountState { .loggedIn(accountType: "fake", email: nil, planType: nil) }
    func beginOfficialLogin() async throws -> URL? { nil }
    func listAvailableSkills() async throws -> [DiscoveredSkill] { [] }
    func run(_ input: AIJobInput) async throws -> AIJobOutput {
        inputs.append(input)
        guard !outputs.isEmpty else { throw AIProviderError(.unknown, "scripted output exhausted") }
        return AIJobOutput(rawJSON: outputs.removeFirst())
    }
    func cancel(jobId: String) async {}
}
