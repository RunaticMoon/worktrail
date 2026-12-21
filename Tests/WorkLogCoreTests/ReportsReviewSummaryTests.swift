import XCTest
@testable import WorkLogCore

/// 제출용 주간보고 제출 전 점검(누락 근거·방치된 진행 업무·마감 지난 업무·확정 계획·지난주 대비)과
/// 버전 상태별 다음 행동 안내. 모두 결정적이며 AI를 호출하지 않는다.
final class ReportsReviewSummaryTests: XCTestCase {
    private var roots: [URL] = []
    private let monday = WorkDate("2026-10-05")!
    private let prior = WorkDate("2026-09-30")!

    override func tearDown() {
        for root in roots { try? FileManager.default.removeItem(at: root) }
        roots = []; super.tearDown()
    }

    private func environment(provider: AIProvider? = nil, aiEnabled: Bool = true) throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReportsReviewSummaryTests-\(UUID().uuidString)")
        roots.append(root)
        let paths = AppPaths(dataRoot: root.appendingPathComponent("data"),
                             backupRoot: root.appendingPathComponent("backups"))
        var settings = AppSettings(); settings.aiEnabled = aiEnabled
        try SettingsStore(fileURL: paths.settingsFile).save(settings)
        return try AppEnvironment.open(AppEnvironmentOptions(
            paths: paths, keyStore: InMemoryVaultKeyStore(),
            authenticator: MockDeviceAuthenticator(), pasteboard: InMemoryPasteboard(),
            aiProvider: provider, clock: FixedClock(WorkCalendar().startOfDay(monday)),
            ids: SequentialIDGenerator()))
    }

    // MARK: - 1. 제출 전 점검

    @MainActor func testSubmissionReviewDetectsMissingEvidenceStaleInProgressOverdueAndConfirmedPlans() async throws {
        let provider = MockAIProvider()
        let env = try environment(provider: provider)

        // (a) 기간 중 사건·활동이 없는 진행 중 업무: 방치 + 근거 없는 진행 항목.
        let stale = try env.tasks.createTask(title: "방치된 진행 업무", initialStatus: .inProgress, workDate: WorkDate("2026-09-20")!)
        // (b) 활동이 있는 완료 업무: 점검 대상 아님.
        let clean = try env.tasks.createTask(title: "근거 있는 완료 업무", initialStatus: .inProgress, workDate: prior)
        _ = try env.tasks.addActivity(taskId: clean.id, body: "검증한 수행 근거", workDate: prior)
        _ = try env.tasks.completeTask(taskId: clean.id, workDate: prior, confirmRemaining: true)
        // (c) 실적 주 종료 전 마감인 미완료 업무: 마감 지남.
        // 기간 전에 만들어야 기간 안 사건이 없어 방치(stale) 대상이 된다. 활동은 범위 밖(마감일 이전)에 남긴다.
        let overdue = try env.tasks.createTask(title: "마감 지난 업무", initialStatus: .inProgress,
                                               workDate: WorkDate("2026-09-20")!,
                                               dueOn: WorkDate("2026-10-02")!)
        _ = try env.tasks.addActivity(taskId: overdue.id, body: "마감 지난 업무의 진행 근거", workDate: WorkDate("2026-09-25")!)
        // (d) 이번 주 확정 계획.
        let planned = try env.tasks.createTask(title: "이번 주 확정 계획", workDate: prior)
        let plan = PlanModel(environment: env)
        plan.load(); plan.generateCandidates()
        let candidate = try XCTUnwrap(plan.candidates.first { $0.taskId == planned.id })
        plan.check(candidate.id, selected: true)
        plan.confirmChecked()
        XCTAssertEqual(try env.plans.confirmedFacts(weekStart: monday).map(\.taskId), [planned.id])

        let model = ReportsModel(environment: env)
        model.useAI = false
        await model.generate()

        let review = try XCTUnwrap(model.submissionReview)
        XCTAssertEqual(review.staleInProgressTaskTitles, [stale.title, overdue.title])
        XCTAssertEqual(review.overdueTaskTitles, [overdue.title])
        XCTAssertEqual(review.confirmedPlanCount, 1)
        XCTAssertTrue(review.hasIssues)
        XCTAssertEqual(review.issueCount,
                       review.itemsWithoutEvidenceTitles.count + review.staleInProgressTaskTitles.count
                           + review.overdueTaskTitles.count)
        // 근거 없는 실적 항목은 방치된 진행 업무와 마감 지난 업무 둘이다. 완료 업무는 근거가 있고 계획 항목은 제외된다.
        XCTAssertEqual(review.itemsWithoutEvidenceTitles.count, 2)
        XCTAssertTrue(review.itemsWithoutEvidenceTitles.contains { $0.contains(stale.title) })
        XCTAssertTrue(review.itemsWithoutEvidenceTitles.contains { $0.contains(overdue.title) })
        XCTAssertFalse(review.itemsWithoutEvidenceTitles.contains { $0.contains(planned.title) })
        XCTAssertNil(review.previousWeekDelta, "지난주 보고서가 없으면 대비 변화는 없다")
        XCTAssertEqual(provider.runCount, 0, "점검 계산은 AI를 호출하지 않는다")
    }

    // MARK: - 2. 지난주 대비 변화

    @MainActor func testSubmissionReviewComputesPreviousWeekDelta() async throws {
        let env = try environment()

        // N-1 주 보고서: 완료 1, 진행 1, 예정 1.
        let donePrev = try env.tasks.createTask(title: "지난주 완료 업무", initialStatus: .inProgress, workDate: prior)
        _ = try env.tasks.addActivity(taskId: donePrev.id, body: "지난주 완료 근거", workDate: prior)
        _ = try env.tasks.completeTask(taskId: donePrev.id, workDate: prior, confirmRemaining: true)
        let openPrev = try env.tasks.createTask(title: "지난주 진행 업무", initialStatus: .inProgress, workDate: prior)
        _ = try env.tasks.addActivity(taskId: openPrev.id, body: "지난주 진행 근거", workDate: prior)
        let plannedPrev = try env.tasks.createTask(title: "지난주 계획 업무", workDate: prior)
        let plan = PlanModel(environment: env)
        plan.load(); plan.generateCandidates()
        let prevCandidate = try XCTUnwrap(plan.candidates.first { $0.taskId == plannedPrev.id })
        plan.check(prevCandidate.id, selected: true)
        plan.confirmChecked()

        let model = ReportsModel(environment: env)
        model.useAI = false
        await model.generate()
        XCTAssertNotNil(model.submissionReview)
        XCTAssertNil(model.submissionReview?.previousWeekDelta, "지난주 보고서가 없으면 대비 변화는 없다")

        // N 주 보고서: 완료 2, 진행 1(지난주에서 이어진 업무), 예정 1.
        let doneA = try env.tasks.createTask(title: "이번 주 완료 업무 A", initialStatus: .inProgress, workDate: monday)
        _ = try env.tasks.addActivity(taskId: doneA.id, body: "이번 주 완료 근거 A", workDate: monday)
        _ = try env.tasks.completeTask(taskId: doneA.id, workDate: monday, confirmRemaining: true)
        let doneB = try env.tasks.createTask(title: "이번 주 완료 업무 B", initialStatus: .inProgress, workDate: monday)
        _ = try env.tasks.addActivity(taskId: doneB.id, body: "이번 주 완료 근거 B", workDate: monday)
        _ = try env.tasks.completeTask(taskId: doneB.id, workDate: monday, confirmRemaining: true)
        let plannedThis = try env.tasks.createTask(title: "이번 주 계획 업무", workDate: monday)
        plan.selectWeek(env.calendar.adding(days: 7, to: monday))
        plan.generateCandidates()
        let thisCandidate = try XCTUnwrap(plan.candidates.first { $0.taskId == plannedThis.id })
        plan.check(thisCandidate.id, selected: true)
        plan.confirmChecked()

        model.reportDate = env.calendar.adding(days: 7, to: monday)
        model.loadSelection()
        await model.generate()
        let delta = try XCTUnwrap(model.submissionReview?.previousWeekDelta)
        XCTAssertEqual(delta.completedCount, 2)
        XCTAssertEqual(delta.inProgressCount, 1, "지난주 진행 업무가 이번 주에도 진행 중이다")
        XCTAssertEqual(delta.plannedCount, 1)
        XCTAssertEqual(delta.previousCompletedCount, 1)
        XCTAssertEqual(delta.previousInProgressCount, 1)
        XCTAssertEqual(delta.previousPlannedCount, 1)
        XCTAssertEqual(delta.completedDelta, 1)
        XCTAssertEqual(delta.inProgressDelta, 0)
        XCTAssertEqual(delta.plannedDelta, 0)

        // 성과자료는 제출 전 점검 대상이 아니다.
        model.family = .performance
        model.performanceDate = prior
        model.loadSelection()
        await model.generate()
        XCTAssertEqual(model.report?.family, .performance)
        XCTAssertNil(model.submissionReview)
    }

    // MARK: - 3. 상태별 다음 행동 안내

    @MainActor func testNextActionHintMatchesVersionStatesAndUnsavedChanges() async throws {
        let env = try environment()
        let task = try env.tasks.createTask(title: "안내 대상 업무", initialStatus: .inProgress, workDate: prior)
        _ = try env.tasks.addActivity(taskId: task.id, body: "안내 대상 근거", workDate: prior)
        let model = ReportsModel(environment: env)
        model.useAI = false

        XCTAssertNil(model.version)
        XCTAssertNil(model.nextActionHint, "버전이 없으면 안내가 없다")

        // v1 초안.
        await model.generate()
        let draftV1Id = try XCTUnwrap(model.version?.id)
        XCTAssertEqual(model.version?.state, .draft)
        XCTAssertEqual(model.nextActionHint, "내용을 검토하고 본문 복사 또는 보고서 확정을 진행하세요.")

        // v1이 초안인 상태에서 새 기록을 반영하면 v1은 대체(superseded)되고 v2 초안이 만들어진다.
        _ = try env.tasks.addActivity(taskId: task.id, body: "새로 도착한 근거", workDate: prior)
        await model.generate()
        XCTAssertEqual(model.version?.state, .draft)
        XCTAssertNotEqual(model.version?.id, draftV1Id)
        XCTAssertEqual(model.versions.first { $0.id == draftV1Id }?.state, .superseded)
        let draftV2Id = try XCTUnwrap(model.version?.id)

        model.selectVersion(draftV1Id)
        XCTAssertEqual(model.version?.state, .superseded)
        XCTAssertEqual(model.nextActionHint,
                       "이전 버전입니다. 최신 버전으로 이동하거나 본문을 참고용으로 복사하세요.")

        // v2 초안 → 저장 전 수정 → 수정본 → 확정본.
        model.selectVersion(draftV2Id)
        XCTAssertEqual(model.version?.state, .draft)
        model.content = "저장 전 수정 본문"
        XCTAssertTrue(model.hasChanges)
        XCTAssertEqual(model.nextActionHint, "변경 내용을 저장(⌘S)한 뒤 복사하거나 보고서를 확정하세요.")

        model.saveEdits()
        XCTAssertEqual(model.version?.state, .edited)
        XCTAssertEqual(model.nextActionHint, "수정한 본문을 복사하거나 보고서 확정으로 버전을 고정하세요.")

        model.confirm()
        XCTAssertEqual(model.version?.state, .confirmed)
        XCTAssertEqual(model.nextActionHint,
                       "확정본입니다. 바로 복사하거나 ‘새 수정본 만들기’로 다음 버전을 작성하세요.")
    }
}
