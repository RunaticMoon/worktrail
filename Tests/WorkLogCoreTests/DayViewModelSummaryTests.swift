import XCTest
@testable import WorkLogCore

final class DayViewModelSummaryTests: XCTestCase {
    private var roots: [URL] = []
    private let calendar = WorkCalendar()
    private let monday = WorkDate("2026-09-28")!
    private let tuesday = WorkDate("2026-09-29")!
    private let wednesday = WorkDate("2026-09-30")!

    override func tearDown() {
        for root in roots { try? FileManager.default.removeItem(at: root) }
        roots = []
        super.tearDown()
    }

    private func instant(_ date: WorkDate, hour: Int = 9) -> Date {
        calendar.startOfDay(date).addingTimeInterval(TimeInterval(hour * 3600))
    }

    private func environment(now: Date, provider: AIProvider? = nil,
                             aiEnabled: Bool = true) throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DayViewModelSummaryTests-\(UUID().uuidString)")
        roots.append(root)
        let paths = AppPaths(dataRoot: root.appendingPathComponent("data"),
                             backupRoot: root.appendingPathComponent("backups"))
        var settings = AppSettings()
        settings.aiEnabled = aiEnabled
        try SettingsStore(fileURL: paths.settingsFile).save(settings)
        return try AppEnvironment.open(AppEnvironmentOptions(
            paths: paths, keyStore: InMemoryVaultKeyStore(),
            authenticator: MockDeviceAuthenticator(), pasteboard: InMemoryPasteboard(),
            aiProvider: provider, clock: FixedClock(now), ids: SequentialIDGenerator()))
    }

    // MARK: 1. 상태별 집계·기한 지남·보류/취소·활동 없는 진행 중

    @MainActor func testDayStatusSummaryCountsStatusesOverdueHeldAndActivityGap() async throws {
        let env = try environment(now: instant(wednesday))
        let tasks = env.tasks

        // 그날 완료 (진행 중 상태였다가 그날 완료)
        let completedToday = try tasks.createTask(title: "오늘 완료", workDate: monday)
        try tasks.changeTaskStatus(taskId: completedToday.id, kind: .started, workDate: monday)
        _ = try tasks.completeTask(taskId: completedToday.id, workDate: wednesday, confirmRemaining: true)

        // 진행 중 + 그날 활동 있음
        let active = try tasks.createTask(title: "진행 중 활동", workDate: monday)
        try tasks.changeTaskStatus(taskId: active.id, kind: .started, workDate: monday)
        _ = try tasks.addActivity(taskId: active.id, body: "오늘 작업", workDate: wednesday)

        // 진행 중 + 활동/시작 없음 (어제 시작, 오늘은 활동 없음)
        let quiet = try tasks.createTask(title: "진행 중 무활동", workDate: monday)
        try tasks.changeTaskStatus(taskId: quiet.id, kind: .started, workDate: tuesday)

        // 계획 + 기한 지남 (어제 마감)
        _ = try tasks.createTask(title: "기한 지난 계획", workDate: monday,
                                 dueOn: tuesday)

        // 계획 + 기한 아님 (오늘 마감)
        _ = try tasks.createTask(title: "오늘 마감 계획", workDate: wednesday,
                                 dueOn: wednesday)

        // 보류 (기한 지났고 completed/cancelled가 아니므로 overdue로 집계된다)
        let held = try tasks.createTask(title: "보류 작업", workDate: monday, dueOn: tuesday)
        try tasks.changeTaskStatus(taskId: held.id, kind: .paused, workDate: monday)

        // 취소 (기한 지났지만 cancelled는 overdue에서 제외)
        let cancelled = try tasks.createTask(title: "취소 작업", workDate: monday, dueOn: tuesday)
        try tasks.changeTaskStatus(taskId: cancelled.id, kind: .cancelled, workDate: monday)

        let day = DayViewModel(environment: env)
        day.selectedDate = wednesday
        day.includeHeldAndCancelled = false
        day.load()

        let summary = try XCTUnwrap(day.summary)
        XCTAssertEqual(summary.completedOnDayCount, 1)
        XCTAssertEqual(summary.inProgressCount, 2)
        XCTAssertEqual(summary.plannedCount, 2)
        // 기한 지난 계획 + 기한 지난 보류. 취소·완료는 제외된다.
        XCTAssertEqual(summary.overdueCount, 2)
        XCTAssertEqual(summary.heldCount, 1)
        XCTAssertEqual(summary.cancelledCount, 1)
        XCTAssertEqual(summary.inProgressWithoutActivityCount, 1)
        XCTAssertNil(summary.dailyReportState)

        // box는 기존 필터 동작을 유지한다: 보류·취소 제외.
        let boxTasks = try XCTUnwrap(day.box?.tasks)
        XCTAssertEqual(boxTasks.count, 5)
        XCTAssertFalse(boxTasks.contains { $0.status == .onHold || $0.status == .cancelled })

        // 토글 켜기: box에 보류·취소 포함, 요약 수치는 그대로.
        day.includeHeldAndCancelled = true
        day.load()
        XCTAssertEqual(day.box?.tasks.count, 7)
        XCTAssertEqual(day.box?.tasks.filter { $0.status == .onHold }.count, 1)
        XCTAssertEqual(day.box?.tasks.filter { $0.status == .cancelled }.count, 1)
        XCTAssertEqual(day.summary, summary)
    }

    // MARK: 2. 일일·주간 보고 상태와 주간 집계, AI 미호출

    @MainActor func testDailyAndWeeklyReportStateReflectedWithoutGeneratingOrInvokingAI() async throws {
        let provider = MockAIProvider()
        let env = try environment(now: instant(wednesday), provider: provider)
        let tasks = env.tasks

        // 월요일: 메모 + 작업 완료 + 활동
        let doneMonday = try tasks.createTask(title: "월요일 완료", workDate: monday)
        _ = try tasks.completeTask(taskId: doneMonday.id, workDate: monday, confirmRemaining: true)
        _ = try tasks.addActivity(taskId: doneMonday.id, body: "월요일 활동", workDate: monday)
        _ = try tasks.captureMemo(body: "월요일 메모", workDate: monday)

        // 화요일: 작업 완료 + 활동
        let doneTuesday = try tasks.createTask(title: "화요일 완료", workDate: tuesday)
        _ = try tasks.completeTask(taskId: doneTuesday.id, workDate: tuesday, confirmRemaining: true)
        _ = try tasks.addActivity(taskId: doneTuesday.id, body: "화요일 활동", workDate: tuesday)

        // 수요일(선택일): 계획 + 메모
        _ = try tasks.createTask(title: "수요일 계획", workDate: wednesday)
        _ = try tasks.captureMemo(body: "수요일 메모", workDate: wednesday)

        // 지난 주 완료 작업은 주간 누적에 들어가지 않는다.
        let lastWeek = calendar.adding(days: -7, to: monday)
        let doneLastWeek = try tasks.createTask(title: "지난주 완료", workDate: lastWeek)
        _ = try tasks.completeTask(taskId: doneLastWeek.id, workDate: lastWeek, confirmRemaining: true)

        // 결정적 일일 성과 리포트 (AI 호출 없음)
        let daily = try await env.reports.generatePerformance(
            periodType: .daily, containing: wednesday, mode: .automatic, useAI: false)
        XCTAssertEqual(daily.report.family, .performance)
        XCTAssertEqual(daily.report.periodKey, wednesday.iso)

        // 제출용 주간보고: periodKey = weekStart.iso (보고 월요일)
        let weekly = try await env.reports.generateSubmission(
            reportDate: monday, mode: .automatic, useAI: false)
        XCTAssertEqual(weekly.report.family, .submission)
        XCTAssertEqual(weekly.report.periodType, .weekly)
        XCTAssertEqual(weekly.report.periodKey, monday.iso)

        let day = DayViewModel(environment: env)
        day.selectedDate = wednesday
        day.load()

        let summary = try XCTUnwrap(day.summary)
        // 결정적 생성물도 상태에 반영되지만, aiSummary는 AI 산출물만 담으므로 nil이다.
        XCTAssertEqual(summary.dailyReportState, .draft)
        XCTAssertNil(day.aiSummary)
        XCTAssertEqual(summary.inProgressCount, 0)
        XCTAssertEqual(summary.plannedCount, 1)

        let week = try XCTUnwrap(day.weekSummary)
        XCTAssertEqual(week.weekStart, monday)
        XCTAssertTrue(week.isCurrentWeek)
        XCTAssertEqual(week.completedTaskCount, 2)
        XCTAssertEqual(week.activityCount, 2)
        XCTAssertEqual(week.memoCount, 2)
        XCTAssertEqual(week.weeklyReportState, .draft)

        // 지난주로 이동하면 isCurrentWeek는 false.
        day.selectedDate = lastWeek
        day.load()
        XCTAssertEqual(day.weekSummary?.isCurrentWeek, false)

        // 확정본 + superseded 버전이 섞여 있으면 superseded가 아닌 활성 상태를 우선한다.
        day.selectedDate = wednesday
        let weeklyVersionId: String
        switch weekly.outcome {
        case .created(let v), .unchanged(let v): weeklyVersionId = v.id
        }
        _ = try env.reports.confirm(versionId: weeklyVersionId)
        day.load()
        XCTAssertEqual(day.weekSummary?.weeklyReportState, .confirmed)

        XCTAssertEqual(provider.runCount, 0)
    }

    // MARK: 3. 불러오기 실패 시 요약 초기화

    @MainActor func testLoadFailureClearsSummaryAndWeekSummary() async throws {
        let env = try environment(now: instant(wednesday))
        let task = try env.tasks.createTask(title: "작업", workDate: wednesday)
        _ = try env.tasks.addActivity(taskId: task.id, body: "활동", workDate: wednesday)

        let day = DayViewModel(environment: env)
        day.selectedDate = wednesday
        day.load()
        XCTAssertNotNil(day.box)
        XCTAssertNotNil(day.summary)
        XCTAssertNotNil(day.weekSummary)
        XCTAssertNil(day.errorMessage)

        env.repo.db.close()
        day.load()

        XCTAssertNil(day.box)
        XCTAssertNil(day.summary)
        XCTAssertNil(day.weekSummary)
        XCTAssertNil(day.aiSummary)
        XCTAssertEqual(day.errorMessage, "하루 기록을 불러오지 못했습니다. 다시 시도하세요.")
    }
}
