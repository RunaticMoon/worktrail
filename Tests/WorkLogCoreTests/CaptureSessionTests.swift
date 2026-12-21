import XCTest
@testable import WorkLogCore

/// O: 빠른 입력 패널의 세 탭(메모/업무/시크릿) 상태와 탭별 일반 초안을 관리하는 세션 모델.
///
/// - 탭 순환·역순·select, 탭 전환이 설정을 바꾸지 않음.
/// - 새 세션 기본 탭(설정 memo/task/secret 각각).
/// - Esc로 닫고 다시 열면 기본 탭으로 시작하되 유형별 초안은 유지, 저장 성공 후 새 세션 기본값 복귀.
/// - 두 일반 초안 독립성, 고정 kind.
/// - Secret 탭 `submitOrdinary`가 false이고 DB 변화가 없음.
/// - 설정 기본값이 Secret이어도 메모 탭 저장 가능.
final class CaptureSessionTests: XCTestCase {
    private var roots: [URL] = []

    override func tearDown() {
        for root in roots { try? FileManager.default.removeItem(at: root) }
        roots = []
        super.tearDown()
    }

    private func environment(defaultKind: CaptureKind = .memo) throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureSessionTests-\(UUID().uuidString)")
        roots.append(root)
        let paths = AppPaths(dataRoot: root.appendingPathComponent("data"),
                             backupRoot: root.appendingPathComponent("backups"))
        var settings = AppSettings()
        settings.aiEnabled = false
        settings.defaultCaptureKind = defaultKind
        try SettingsStore(fileURL: paths.settingsFile).save(settings)
        return try AppEnvironment.open(AppEnvironmentOptions(
            paths: paths, keyStore: InMemoryVaultKeyStore(),
            authenticator: MockDeviceAuthenticator(), pasteboard: InMemoryPasteboard(),
            aiProvider: nil,
            clock: FixedClock(Date(timeIntervalSince1970: 1_700_000_000)),
            ids: SequentialIDGenerator()))
    }

    private func memoCount(_ env: AppEnvironment) throws -> Int {
        let today = env.calendar.workDate(of: env.options.clock.now())
        return try env.repo.memos(on: today).count
    }

    // MARK: - 탭 순환·select

    @MainActor
    func testTabOrderAndCycling() async throws {
        XCTAssertEqual(CaptureSessionModel.tabOrder, [.memo, .task, .secret])

        let model = CaptureSessionModel(environment: try environment())
        model.beginSession()
        XCTAssertEqual(model.tab, .memo)

        model.cycleTab(backwards: false)
        XCTAssertEqual(model.tab, .task)
        model.cycleTab(backwards: false)
        XCTAssertEqual(model.tab, .secret)
        model.cycleTab(backwards: false)
        XCTAssertEqual(model.tab, .memo, "정방향 순환은 memo로 돌아온다")

        model.cycleTab(backwards: true)
        XCTAssertEqual(model.tab, .secret)
        model.cycleTab(backwards: true)
        XCTAssertEqual(model.tab, .task)
        model.cycleTab(backwards: true)
        XCTAssertEqual(model.tab, .memo, "역순 순환은 memo로 돌아온다")

        model.select(.secret)
        XCTAssertTrue(model.isSecretTab)
        XCTAssertNil(model.activeDraft)
        model.select(.task)
        XCTAssertFalse(model.isSecretTab)
        XCTAssertTrue(model.activeDraft === model.taskDraft)
    }

    @MainActor
    func testTabSwitchDoesNotChangeSettings() async throws {
        let env = try environment(defaultKind: .memo)
        let model = CaptureSessionModel(environment: env)
        model.beginSession()

        model.select(.task)
        model.cycleTab(backwards: false)   // secret
        model.cycleTab(backwards: true)    // task
        model.select(.memo)

        XCTAssertEqual(env.settings.defaultCaptureKind, .memo, "탭 전환은 설정을 바꾸지 않는다")
    }

    // MARK: - 새 세션 기본 탭

    @MainActor
    func testBeginSessionUsesDefaultTabForEachSetting() async throws {
        for kind in CaptureKind.allCases {
            let env = try environment(defaultKind: kind)
            let model = CaptureSessionModel(environment: env)
            model.beginSession()
            XCTAssertEqual(model.tab, kind, "새 세션 기본 탭 = 설정 \(kind)")
            XCTAssertEqual(model.isSecretTab, kind == .secret)
            XCTAssertEqual(model.activeDraft != nil, kind != .secret)
        }
    }

    @MainActor
    func testDraftKindsAreFixedRegardlessOfDefault() async throws {
        for kind in CaptureKind.allCases {
            let env = try environment(defaultKind: kind)
            let model = CaptureSessionModel(environment: env)
            model.beginSession()
            XCTAssertEqual(model.memoDraft.kind, .memo, "설정 \(kind)에서도 메모 초안 kind 고정")
            XCTAssertEqual(model.taskDraft.kind, .task, "설정 \(kind)에서도 업무 초안 kind 고정")
        }
    }

    // MARK: - Esc 재열기 보존 / 저장 후 초기화

    @MainActor
    func testReopenAfterEscStartsAtDefaultTabAndPreservesDrafts() async throws {
        let env = try environment(defaultKind: .memo)
        let model = CaptureSessionModel(environment: env)
        model.beginSession()

        model.select(.task)
        model.memoDraft.text = "메모 초안"
        model.taskDraft.text = "업무 초안\n둘째 줄"

        // Esc 닫기: 별도 정리 호출 없이 패널을 다시 연다.
        model.beginSession()

        XCTAssertEqual(model.tab, .memo, "다시 열면 이전 탭이 아니라 기본 유형으로 시작")
        XCTAssertEqual(model.memoDraft.text, "메모 초안", "메모 초안은 지워지지 않는다")
        XCTAssertEqual(model.taskDraft.text, "업무 초안\n둘째 줄", "업무 초안은 지워지지 않는다")
    }

    @MainActor
    func testReopenRefreshesCancelledTaskSuggestionsWithoutLosingDraft() async throws {
        let env = try environment(defaultKind: .task)
        let task = try env.tasks.createTask(title: "진행하던 업무")
        let session = CaptureSessionModel(environment: env)
        session.beginSession()
        XCTAssertEqual(session.taskDraft.filteredTasks.map(\.id), [task.id])
        session.taskDraft.taskSelection = .existing(task.id)
        session.taskDraft.text = "보존할 진행 기록 초안"

        try env.tasks.changeTaskStatus(taskId: task.id, kind: .cancelled)
        session.beginSession()

        XCTAssertTrue(session.taskDraft.filteredTasks.isEmpty)
        XCTAssertEqual(session.taskDraft.taskSelection, .existing(task.id))
        XCTAssertEqual(session.taskDraft.text, "보존할 진행 기록 초안")
        XCTAssertEqual(session.taskDraft.tasks.first?.cachedStatus, .cancelled)
        XCTAssertEqual(try env.repo.tasks().count, 1, "취소된 업무 기록은 삭제하지 않는다")

        try env.tasks.changeTaskStatus(taskId: task.id, kind: .resumed)
        session.beginSession()
        XCTAssertEqual(session.taskDraft.filteredTasks.map(\.id), [task.id], "명시적으로 재개한 업무는 다시 제안한다")
        XCTAssertEqual(session.taskDraft.text, "보존할 진행 기록 초안")
    }

    @MainActor
    func testSaveCompletionReturnsToDefaultSession() async throws {
        let env = try environment(defaultKind: .memo)
        let model = CaptureSessionModel(environment: env)
        model.beginSession()
        model.select(.task)
        model.taskDraft.text = "저장할 업무"

        XCTAssertTrue(model.submitOrdinary())
        model.markSessionCompleted()
        model.beginSession()

        XCTAssertEqual(model.tab, .memo, "저장 성공 후 새 세션은 기본 탭으로 복귀")
        XCTAssertTrue(model.memoDraft.text.isEmpty)
        XCTAssertTrue(model.taskDraft.text.isEmpty)
        XCTAssertEqual(model.memoDraft.kind, .memo)
        XCTAssertEqual(model.taskDraft.kind, .task, "제출 후에도 업무 초안 kind 고정")
    }

    @MainActor
    func testSaveCompletionWithTaskDefaultReturnsToTaskSession() async throws {
        let env = try environment(defaultKind: .task)
        let model = CaptureSessionModel(environment: env)
        model.beginSession()
        model.select(.memo)
        model.memoDraft.text = "저장할 메모"

        XCTAssertTrue(model.submitOrdinary())
        model.markSessionCompleted()
        model.beginSession()

        XCTAssertEqual(model.tab, .task, "기본값이 task면 새 세션 탭도 task")
        XCTAssertTrue(model.memoDraft.text.isEmpty)
    }

    // MARK: - 초안 독립성

    @MainActor
    func testDraftsAreIndependent() async throws {
        let env = try environment(defaultKind: .memo)
        let model = CaptureSessionModel(environment: env)
        model.beginSession()

        model.memoDraft.text = "메모 본문"
        model.taskDraft.text = "업무 본문"
        XCTAssertEqual(model.memoDraft.text, "메모 본문")
        XCTAssertEqual(model.taskDraft.text, "업무 본문")

        model.select(.memo)
        XCTAssertTrue(model.submitOrdinary())
        XCTAssertTrue(model.memoDraft.text.isEmpty, "메모 제출 후 메모 초안만 비운다")
        XCTAssertEqual(model.taskDraft.text, "업무 본문", "업무 초안은 영향받지 않는다")
        XCTAssertEqual(model.taskDraft.kind, .task)
    }

    // MARK: - Secret 탭 디스패치

    @MainActor
    func testSecretTabSubmitIsNoOpAndWritesNothing() async throws {
        let env = try environment(defaultKind: .memo)
        let model = CaptureSessionModel(environment: env)
        model.beginSession()
        model.memoDraft.text = "저장하면 안 되는 메모"
        model.taskDraft.text = "저장하면 안 되는 업무"

        model.select(.secret)
        let memosBefore = try memoCount(env)
        let tasksBefore = try env.repo.tasks().count

        XCTAssertFalse(model.submitOrdinary(), "Secret 탭에서는 일반 제출을 실행하지 않는다")
        XCTAssertNil(model.activeDraft)
        XCTAssertTrue(model.isSecretTab)
        XCTAssertEqual(model.memoDraft.text, "저장하면 안 되는 메모")
        XCTAssertEqual(model.taskDraft.text, "저장하면 안 되는 업무")
        XCTAssertNil(model.memoDraft.lastSavedId)
        XCTAssertNil(model.taskDraft.lastSavedId)
        XCTAssertEqual(try memoCount(env), memosBefore, "DB에 메모가 추가되지 않는다")
        XCTAssertEqual(try env.repo.tasks().count, tasksBefore, "DB에 업무가 추가되지 않는다")
    }

    @MainActor
    func testSecretDefaultStillAllowsMemoTabSubmit() async throws {
        let env = try environment(defaultKind: .secret)
        let model = CaptureSessionModel(environment: env)
        model.beginSession()
        XCTAssertEqual(model.tab, .secret)
        XCTAssertTrue(model.isSecretTab)

        model.select(.memo)
        model.memoDraft.text = "시크릿 기본값에서 저장한 메모"
        XCTAssertTrue(model.submitOrdinary())

        let id = try XCTUnwrap(model.memoDraft.lastSavedId)
        XCTAssertEqual(try env.repo.memo(id: id)?.body, "시크릿 기본값에서 저장한 메모")
        XCTAssertEqual(try env.repo.tasks().count, 0)
    }

    @MainActor
    func testMemoTabSubmitSavesMemoWhenDefaultIsTask() async throws {
        let env = try environment(defaultKind: .task)
        let model = CaptureSessionModel(environment: env)
        model.beginSession()
        model.select(.memo)
        model.memoDraft.text = "task 기본값에서도 메모"

        XCTAssertTrue(model.submitOrdinary())
        let id = try XCTUnwrap(model.memoDraft.lastSavedId)
        XCTAssertEqual(try env.repo.memo(id: id)?.body, "task 기본값에서도 메모")
        XCTAssertEqual(try env.repo.tasks().count, 0, "메모 탭 제출이 업무를 만들지 않는다")
    }

    // MARK: - 날짜 기본값 / 업무 진행 기록 준비

    @MainActor
    func testBeginSessionDefaultDateSeedsEmptyDrafts() async throws {
        let env = try environment(defaultKind: .memo)
        let model = CaptureSessionModel(environment: env)
        let target = WorkDate(year: 2026, month: 10, day: 5)

        model.beginSession(defaultDate: target)

        XCTAssertEqual(model.memoDraft.workDate, target, "빈 메모 초안은 기본 날짜로 채운다")
        XCTAssertEqual(model.taskDraft.workDate, target, "빈 업무 초안도 기본 날짜로 채운다")
        XCTAssertTrue(model.memoDraft.text.isEmpty)
        XCTAssertTrue(model.taskDraft.text.isEmpty)
    }

    @MainActor
    func testBeginSessionDefaultDateDoesNotOverwriteNonEmptyDraft() async throws {
        let env = try environment(defaultKind: .memo)
        let model = CaptureSessionModel(environment: env)
        let today = env.calendar.workDate(of: env.options.clock.now())
        let target = WorkDate(year: 2026, month: 10, day: 5)
        model.beginSession()

        model.memoDraft.text = "입력 중인 메모"
        model.beginSession(defaultDate: target)

        XCTAssertEqual(model.memoDraft.workDate, today, "입력 중인 메모 초안의 업무일은 덮어쓰지 않는다")
        XCTAssertEqual(model.memoDraft.text, "입력 중인 메모")
        XCTAssertEqual(model.taskDraft.workDate, target, "비어 있는 업무 초안은 기본 날짜로 채운다")

        model.taskDraft.text = "입력 중인 업무"
        model.beginSession(defaultDate: WorkDate(year: 2026, month: 10, day: 6))
        XCTAssertEqual(model.taskDraft.workDate, target, "입력 중인 업무 초안의 업무일은 덮어쓰지 않는다")
        XCTAssertEqual(model.taskDraft.text, "입력 중인 업무")
    }

    @MainActor
    func testPrepareTaskActivityPrefillsExistingTaskWhenDraftIsEmpty() async throws {
        let env = try environment(defaultKind: .memo)
        let task = try env.tasks.createTask(title: "진행 기록을 받을 업무")
        let model = CaptureSessionModel(environment: env)
        let target = WorkDate(year: 2026, month: 10, day: 5)
        model.beginSession()

        XCTAssertTrue(model.prepareTaskActivity(taskId: task.id, defaultDate: target))

        XCTAssertEqual(model.tab, .task, "업무 탭을 선택한다")
        XCTAssertEqual(model.taskDraft.taskSelection, .existing(task.id))
        XCTAssertEqual(model.taskDraft.taskAction, .addActivity)
        XCTAssertEqual(model.taskDraft.workDate, target)
        XCTAssertTrue(model.taskDraft.text.isEmpty)
        XCTAssertTrue(model.taskDraft.tasks.contains(where: { $0.id == task.id }), "후보를 다시 불러온다")
        XCTAssertEqual(model.memoDraft.kind, .memo)
        XCTAssertEqual(model.taskDraft.kind, .task)
    }

    @MainActor
    func testPrepareTaskActivityPreservesExistingUnsavedDraft() async throws {
        let env = try environment(defaultKind: .memo)
        let task = try env.tasks.createTask(title: "대상 업무")
        let model = CaptureSessionModel(environment: env)
        let today = env.calendar.workDate(of: env.options.clock.now())
        model.beginSession()

        model.taskDraft.text = "보존할 업무 초안"
        XCTAssertFalse(model.prepareTaskActivity(taskId: task.id, defaultDate: WorkDate(year: 2026, month: 10, day: 5)))

        XCTAssertEqual(model.tab, .task, "업무 탭은 선택한다")
        XCTAssertEqual(model.taskDraft.text, "보존할 업무 초안")
        XCTAssertEqual(model.taskDraft.taskSelection, .newTask, "사용자 선택을 덮어쓰지 않는다")
        XCTAssertEqual(model.taskDraft.workDate, today, "사용자 업무일을 덮어쓰지 않는다")
    }

    // MARK: - detach

    @MainActor
    func testDetachReleasesEnvironmentAndLaterCallsAreHarmless() async throws {
        var env: AppEnvironment? = try environment()
        weak var weakEnvironment: AppEnvironment?
        weakEnvironment = env
        let model = CaptureSessionModel(environment: try XCTUnwrap(env))
        model.beginSession()
        model.memoDraft.text = "초안"

        model.detach()
        env = nil
        XCTAssertNil(weakEnvironment, "detach가 environment 참조를 놓는다")

        // 이후 호출은 무해해야 한다.
        model.beginSession()
        model.select(.task)
        XCTAssertEqual(model.tab, .task)
        model.memoDraft.text = "detach 후 초안"
        XCTAssertFalse(model.submitOrdinary(), "저장소가 없으면 일반 제출은 무해하게 실패한다")
        model.memoDraft.resetDefaults()
        model.memoDraft.reloadCandidates()
        XCTAssertNil(model.memoDraft.errorMessage)
    }
}
