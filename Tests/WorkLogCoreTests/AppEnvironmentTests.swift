import XCTest
@testable import WorkLogCore

/// WLOG-45A3 Z: 앱 구성 루트(AppEnvironment).
///
/// macOS 앱·CLI가 공유하는 조립 지점을 검증한다. 실제 Keychain·LocalAuthentication·
/// NSPasteboard 어댑터는 Linux에서 검증하지 않는다(메모리 Mock 사용).
final class AppEnvironmentTests: XCTestCase {

    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppEnvironmentTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    /// 임시 루트 아래 dataRoot/backupRoot를 가진 AppPaths.
    private func makePaths() throws -> AppPaths {
        let root = try makeTempDir()
        return AppPaths(dataRoot: root.appendingPathComponent("data", isDirectory: true),
                        backupRoot: root.appendingPathComponent("backups", isDirectory: true))
    }

    private func fixedClock() -> FixedClock {
        FixedClock(Date(timeIntervalSince1970: 1_700_000_000))
    }

    private func makeOptions(paths: AppPaths,
                             keyStore: VaultKeyStore = InMemoryVaultKeyStore(),
                             authenticator: DeviceAuthenticator = MockDeviceAuthenticator(),
                             pasteboard: WorkLogCore.Pasteboard = InMemoryPasteboard(),
                             aiProvider: AIProvider? = nil,
                             clock: Clock? = nil,
                             ids: IDGenerator = SequentialIDGenerator()) -> AppEnvironmentOptions {
        AppEnvironmentOptions(paths: paths, keyStore: keyStore, authenticator: authenticator,
                              pasteboard: pasteboard, aiProvider: aiProvider,
                              clock: clock ?? fixedClock(), ids: ids)
    }

    private func permissions(_ url: URL) -> Int {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    /// 저장된 키 id를 기록하는 키 저장소(키 삭제 시나리오용).
    private final class RecordingVaultKeyStore: VaultKeyStore, @unchecked Sendable {
        private let inner = InMemoryVaultKeyStore()
        private let lock = NSLock()
        private var ids: [String] = []

        func loadKey(id: String) throws -> Data? { try inner.loadKey(id: id) }
        func storeKey(_ key: Data, id: String) throws {
            try inner.storeKey(key, id: id)
            lock.lock(); ids.append(id); lock.unlock()
        }
        func deleteKey(id: String) throws { try inner.deleteKey(id: id) }

        var storedIds: [String] {
            lock.lock(); defer { lock.unlock() }
            return ids
        }
    }

    // MARK: - 1. 두 DB 분리 + 디렉터리 권한

    func testOpenCreatesSeparateDatabasesWithOwnerOnlyDirectories() throws {
        let paths = try makePaths()
        let env = try AppEnvironment.open(makeOptions(paths: paths))

        XCTAssertEqual(env.repo.db.path, paths.workDatabase.path)
        XCTAssertNotEqual(paths.workDatabase.path, paths.vaultDatabase.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.workDatabase.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.vaultDatabase.path))

        for dir in [paths.dataRoot,
                    paths.workDatabase.deletingLastPathComponent(),
                    paths.vaultDatabase.deletingLastPathComponent(),
                    paths.backupRoot] {
            XCTAssertEqual(permissions(dir), 0o700, "디렉터리 권한이 0700이어야 함: \(dir.path)")
        }
    }

    // MARK: - 2. AI 비활성 + Memo 기록·검색 정상

    func testNilProviderDisablesAIButMemoWorks() throws {
        let env = try AppEnvironment.open(makeOptions(paths: try makePaths()))

        XCTAssertNil(env.aiRunner)
        XCTAssertNil(env.memoLinks)
        XCTAssertNil(env.quiz)
        XCTAssertNil(env.groundedAnswers)

        let memo = try env.tasks.captureMemo(body: "아키텍처 정리 회의 공유")
        let hits = try env.search.search(SearchQuery(text: "아키텍처"))
        XCTAssertTrue(hits.contains { $0.sourceType == .memo && $0.sourceId == memo.id })
    }

    // MARK: - 3. MockAIProvider 제공 + aiEnabled=false면 비활성

    func testProviderEnablesAIUnlessDisabledInSettings() throws {
        let paths = try makePaths()
        let provider = MockAIProvider()
        let env = try AppEnvironment.open(makeOptions(paths: paths, aiProvider: provider))
        XCTAssertNotNil(env.aiRunner)
        XCTAssertNotNil(env.groundedAnswers)

        var disabled = env.settings
        disabled.aiEnabled = false
        try env.updateSettings(disabled)

        let reopened = try AppEnvironment.open(makeOptions(paths: paths, aiProvider: provider))
        XCTAssertNil(reopened.aiRunner)
        XCTAssertNil(reopened.memoLinks)
        XCTAssertNil(reopened.quiz)
        XCTAssertNil(reopened.groundedAnswers)
        XCTAssertFalse(reopened.settings.aiEnabled)
    }

    // MARK: - 4. onLaunch 시드·백업

    func testOnLaunchSeedsTemplatesAndCreatesBackupOnce() throws {
        let paths = try makePaths()
        let env = try AppEnvironment.open(makeOptions(paths: paths))

        let first = env.onLaunch()
        XCTAssertEqual(first.seededTemplates, 7)
        XCTAssertTrue(first.backupCreated)
        XCTAssertNil(first.backupError)

        let backupEntries = try FileManager.default.contentsOfDirectory(atPath: paths.backupRoot.path)
            .filter { !$0.hasPrefix(".") }
        XCTAssertFalse(backupEntries.isEmpty, "backupRoot에 백업 디렉터리가 있어야 함")

        let second = env.onLaunch()
        XCTAssertEqual(second.seededTemplates, 0)
    }

    func testOnLaunchHealthyHasNoLaunchIssues() throws {
        let env = try AppEnvironment.open(makeOptions(paths: try makePaths(), aiProvider: MockAIProvider()))
        XCTAssertEqual(env.onLaunch().launchIssues, [])
    }

    func testOnLaunchCollectsNonFatalRecoveryFailures() throws {
        let env = try AppEnvironment.open(makeOptions(paths: try makePaths(), aiProvider: MockAIProvider()))
        XCTAssertEqual(env.onLaunch().launchIssues, [])
        _ = try env.tasks.captureMemo(body: "복구 실패 수집 확인")
        // 복구 단계가 읽는 테이블을 치워 각 단계를 실패시킨다. 앱 시작은 report를 돌려줘야 한다.
        for table in ["report_template", "ai_job", "task", "search_doc"] {
            try env.repo.db.execute("ALTER TABLE \(table) RENAME TO \(table)_gone")
        }

        let report = env.onLaunch()
        XCTAssertEqual(report.seededTemplates, 0)
        XCTAssertEqual(report.recoveredAIJobs, 0)
        XCTAssertEqual(report.launchIssues, [
            "기본 템플릿을 준비하지 못했습니다.",
            "중단된 AI 작업을 복구하지 못했습니다.",
            "업무 상태 캐시를 다시 계산하지 못했습니다.",
            "검색 색인을 복구하지 못했습니다.",
        ])
        XCTAssertFalse(report.launchIssues.joined().contains("SQL"), "내부 오류 문구는 담지 않는다")
    }

    func testOnLaunchAppliesBackupRetention() throws {
        let paths = try makePaths()
        let clock = fixedClock()
        let env = try AppEnvironment.open(makeOptions(paths: paths, clock: clock))

        let first = env.onLaunch()
        XCTAssertTrue(first.backupCreated)
        XCTAssertEqual(first.removedBackups, [])
        let oldIds = try env.backup.listBackups().map(\.id)
        XCTAssertEqual(oldIds.count, 1)

        // 보관 기간(기본 30일)보다 뒤에 내용이 바뀐 상태로 다시 시작하면 새 백업을 만들고 오래된 것을 지운다.
        clock.advance(by: 40 * 86_400)
        _ = try env.tasks.captureMemo(body: "보관 기간 확인용 메모")
        let second = env.onLaunch()
        XCTAssertTrue(second.backupCreated)
        XCTAssertNil(second.backupError)
        XCTAssertEqual(second.removedBackups, oldIds)
        let remaining = try env.backup.listBackups()
        XCTAssertEqual(remaining.count, 1)
        XCTAssertFalse(remaining.contains { oldIds.contains($0.id) })
    }

    // MARK: - 4b. 예약 작업 → 리포트 생성 연결

    func testScheduledJobsGenerateSeparateSubmissionAndPerformanceReports() async throws {
        let paths = try makePaths()
        // 2026-10-05(월) 10:00 KST: 월요일 09:00 제출용 준비와 지난주 성과 작업이 모두 지난 시각.
        let now = ISO8601DateFormatter().date(from: "2026-10-05T01:00:00Z")!
        let env = try AppEnvironment.open(makeOptions(paths: paths, clock: FixedClock(now)))
        _ = env.onLaunch()
        XCTAssertNil(env.aiRunner)

        let task = try env.tasks.createTask(title: "포맷터 도입",
                                            workDate: WorkDate(year: 2026, month: 9, day: 30))
        _ = try env.tasks.addActivity(taskId: task.id, body: "전체 코드 포맷 적용",
                                      workDate: WorkDate(year: 2026, month: 10, day: 1))

        let processed = try await env.runScheduledReports(since: WorkDate(year: 2026, month: 9, day: 28))
        XCTAssertFalse(processed.isEmpty)
        XCTAssertTrue(processed.allSatisfy { $0.state == .succeeded },
                      "\(processed.map { "\($0.type.rawValue) \($0.state.rawValue) \($0.lastError ?? "")" })")
        XCTAssertTrue(processed.contains { $0.type == .mondayReview })
        XCTAssertTrue(processed.contains { $0.type == .weeklyPerformance })

        let submission = try XCTUnwrap(env.repo.report(family: .submission, periodType: .weekly,
                                                       periodKey: "2026-10-05"))
        let performance = try XCTUnwrap(env.repo.reports(family: .performance)
            .first { $0.periodType == .weekly })
        XCTAssertNotEqual(submission.id, performance.id)
        XCTAssertFalse(try env.repo.reportVersions(reportId: submission.id).isEmpty)
        XCTAssertFalse(try env.repo.reportVersions(reportId: performance.id).isEmpty)
        XCTAssertTrue(try env.repo.reports(family: .submission).allSatisfy { $0.family == .submission })

        // 다시 실행해도 이미 성공한 작업은 재실행하지 않는다.
        let again = try await env.runScheduledReports(since: WorkDate(year: 2026, month: 9, day: 28))
        XCTAssertTrue(again.isEmpty)
    }

    // MARK: - 4c. 예약 실행은 런타임 aiEnabled 설정을 따른다

    func testScheduledReportsHonorRuntimeAIEnabledSetting() async throws {
        let paths = try makePaths()
        let now = ISO8601DateFormatter().date(from: "2026-10-05T01:00:00Z")!
        let provider = MockAIProvider()
        let env = try AppEnvironment.open(makeOptions(paths: paths, aiProvider: provider,
                                                      clock: FixedClock(now)))
        _ = env.onLaunch()
        XCTAssertNotNil(env.aiRunner, "open 시점에는 AI가 켜져 있다")
        XCTAssertTrue(env.settings.aiEnabled)

        let task = try env.tasks.createTask(title: "포맷터 도입",
                                            workDate: WorkDate(year: 2026, month: 9, day: 30))
        _ = try env.tasks.addActivity(taskId: task.id, body: "전체 코드 포맷 적용",
                                      workDate: WorkDate(year: 2026, month: 10, day: 1))

        // 재시작 없이 런타임에 AI를 끈다. aiRunner는 남아 있지만 예약 리포트는 AI를 부르면 안 된다.
        var disabled = env.settings
        disabled.aiEnabled = false
        try env.updateSettings(disabled)

        let processed = try await env.runScheduledReports(since: WorkDate(year: 2026, month: 9, day: 28))
        XCTAssertFalse(processed.isEmpty)
        XCTAssertEqual(provider.runCount, 0, "런타임에 AI를 끄면 예약 리포트도 AI를 부르지 않는다")

        // 결정적 초안으로 생성되었는지 확인.
        let submission = try XCTUnwrap(env.repo.report(family: .submission, periodType: .weekly,
                                                       periodKey: "2026-10-05"))
        let version = try XCTUnwrap(env.repo.reportVersions(reportId: submission.id).last)
        XCTAssertEqual(version.generator, "deterministic")
    }

    // MARK: - 5. updateSettings 반영·지속·검증

    func testUpdateSettingsAppliesAndPersists() throws {
        let paths = try makePaths()
        let env = try AppEnvironment.open(makeOptions(paths: paths))

        var changed = env.settings
        changed.secretIdleLockMinutes = 10
        changed.clipboardClearSeconds = 30
        try env.updateSettings(changed)

        XCTAssertEqual(env.vaultSession.idleTimeout, 600)
        XCTAssertEqual(env.clipboard.clearAfter, 30)

        let reopened = try AppEnvironment.open(makeOptions(paths: paths))
        XCTAssertEqual(reopened.settings.secretIdleLockMinutes, 10)
        XCTAssertEqual(reopened.settings.clipboardClearSeconds, 30)
        XCTAssertEqual(reopened.vaultSession.idleTimeout, 600)
        XCTAssertEqual(reopened.clipboard.clearAfter, 30)

        var invalid = env.settings
        invalid.secretIdleLockMinutes = 0
        XCTAssertThrowsError(try env.updateSettings(invalid))
        XCTAssertEqual(env.settings.secretIdleLockMinutes, 10)
        XCTAssertEqual(env.vaultSession.idleTimeout, 600)
    }

    // MARK: - 6. lockSecrets

    func testLockSecretsLocksVaultSession() async throws {
        let env = try AppEnvironment.open(makeOptions(paths: try makePaths()))

        try await env.vaultSession.unlock(reason: "테스트")
        XCTAssertEqual(env.vaultSession.state, .unlocked)

        env.lockSecrets(.screenLocked)
        XCTAssertEqual(env.vaultSession.state, .locked)
    }

    // MARK: - 7. AI guard: vault DB 경로 차단

    func testAIPayloadGuardBlocksVaultPath() async throws {
        let paths = try makePaths()
        let env = try AppEnvironment.open(makeOptions(paths: paths,
                                                      aiProvider: MockAIProvider()))
        let runner = try XCTUnwrap(env.aiRunner)

        let request = AIJobRequest(jobType: .evidenceQuiz,
                                   instructions: "요약해줘",
                                   payloadJSON: "{\"path\":\"\(paths.vaultDatabase.path)\"}")

        do {
            _ = try await runner.submit(request)
            XCTFail("vault 경로가 든 AI 입력은 차단되어야 함")
        } catch let error as WorkLogError {
            guard case .policyBlocked = error else {
                return XCTFail("policyBlocked여야 함: \(error)")
            }
        }
    }

    // MARK: - 8. 키 삭제 후 재open + unlock vaultKeyMissing

    func testOpenSucceedsWithoutKeyAndUnlockReportsMissing() async throws {
        let paths = try makePaths()
        let keyStore = RecordingVaultKeyStore()

        let initial = try AppEnvironment.open(makeOptions(paths: paths, keyStore: keyStore))
        try await initial.vaultSession.unlock(reason: "가짜 보관함 최초 사용")
        let keyId = try XCTUnwrap(keyStore.storedIds.first)
        try keyStore.deleteKey(id: keyId)

        // open은 실패하지 않는다(기존 데이터 보존).
        let reopened = try AppEnvironment.open(makeOptions(paths: paths, keyStore: keyStore))

        do {
            try await reopened.vaultSession.unlock(reason: "테스트")
            XCTFail("키가 없으면 unlock은 vaultKeyMissing이어야 함")
        } catch let error as WorkLogError {
            XCTAssertEqual(error, .vaultKeyMissing)
        }
    }

    // MARK: - 9. 시작 시 catch-up 범위 제한

    /// AI 입력 payloadJSON에서 리포트 구간 시작을 꺼내기 위한 최소 디코딩 뷰.
    private struct CatchUpPayload: Decodable {
        struct Facts: Decodable {
            struct Range: Decodable { let start: WorkDate }
            let range: Range
        }
        let facts: Facts
    }

    private func payloadStarts(_ provider: MockAIProvider) throws -> [WorkDate] {
        // 형식이 틀린 응답을 고쳐 달라는 재요청은 같은 리포트이므로 빼고 센다.
        try provider.receivedInputs.filter { !$0.payloadJSON.contains("\"previousOutput\"") }.map {
            try JSONDecoder().decode(CatchUpPayload.self,
                                     from: Data($0.payloadJSON.utf8)).facts.range.start
        }
    }

    func testStartupCatchUpBoundsSinceToLookbackWindow() async throws {
        let paths = try makePaths()
        let clock = fixedClock()
        let env = try AppEnvironment.open(makeOptions(paths: paths, clock: clock))
        let today = env.calendar.workDate(of: clock.now())
        let oldest = env.calendar.adding(days: -400, to: today)
        let yesterday = env.calendar.adding(days: -1, to: today)
        _ = try env.tasks.captureMemo(body: "아주 오래된 기록", workDate: oldest)
        _ = try env.tasks.captureMemo(body: "어제 기록", workDate: yesterday)

        XCTAssertEqual(try env.repo.earliestRecordedWorkDate(), oldest)

        let processed = try await env.runStartupCatchUp()
        let daily = processed.filter { $0.type == .dailyClose }
        XCTAssertFalse(daily.isEmpty, "catch-up은 dailyClose를 만들어야 함")
        let floor = env.calendar.adding(days: -92, to: today)
        let keys = daily.compactMap { WorkDate($0.periodKey) }
        XCTAssertEqual(keys.count, daily.count)
        XCTAssertTrue(keys.allSatisfy { $0 >= floor },
                      "400일 전 기록이 있어도 dailyClose는 92일 창 안에서만: \(keys.map(\.iso))")
        XCTAssertFalse(keys.contains(oldest))
    }

    func testStartupCatchUpUsesAIOnlyForRecentJobs() async throws {
        let paths = try makePaths()
        // 2026-10-19(월) 10:00 KST: catch-up 시작(10일 전)이 같은 달·분기 안이라 월/분기 작업이 없다.
        let now = ISO8601DateFormatter().date(from: "2026-10-19T01:00:00Z")!
        let provider = MockAIProvider()
        let env = try AppEnvironment.open(makeOptions(paths: paths, aiProvider: provider,
                                                      clock: FixedClock(now)))
        _ = env.onLaunch()
        let today = env.calendar.workDate(of: now)
        let old = env.calendar.adding(days: -10, to: today)
        let recent = env.calendar.adding(days: -2, to: today)
        let task = try env.tasks.createTask(title: "기록한 업무", workDate: old)
        _ = try env.tasks.addActivity(taskId: task.id, body: "열흘 전 기록", workDate: old)
        _ = try env.tasks.addActivity(taskId: task.id, body: "이틀 전 기록", workDate: recent)

        _ = try await env.runStartupCatchUp()

        let cutoff = env.calendar.adding(days: -7, to: today)
        let starts = try payloadStarts(provider)
        XCTAssertFalse(starts.isEmpty, "최근 작업에는 AI가 쓰여야 한다")
        XCTAssertTrue(starts.allSatisfy { $0 >= cutoff },
                      "AI 입력은 최근 7일 작업에만: \(starts.map(\.iso))")
        XCTAssertFalse(starts.contains(old), "10일 전 작업에는 AI를 쓰지 않는다")

        // 오래된 dailyClose 리포트는 AI 없이 결정적 초안으로 저장된다.
        let oldReport = try XCTUnwrap(env.repo.report(family: .performance, periodType: .daily,
                                                       periodKey: old.iso))
        let oldVersion = try XCTUnwrap(env.repo.reportVersions(reportId: oldReport.id).last)
        XCTAssertEqual(oldVersion.generator, "deterministic")
    }

    func testStartupCatchUpWithoutRecordsUsesYesterday() async throws {
        let paths = try makePaths()
        let clock = fixedClock()
        let env = try AppEnvironment.open(makeOptions(paths: paths, clock: clock))
        let today = env.calendar.workDate(of: clock.now())
        XCTAssertNil(try env.repo.earliestRecordedWorkDate())

        let processed = try await env.runStartupCatchUp()
        let daily = processed.filter { $0.type == .dailyClose }
        XCTAssertEqual(daily.map(\.periodKey),
                       [env.calendar.adding(days: -1, to: today).iso],
                       "기록이 없으면 since=어제")
    }

    func testEarliestRecordedWorkDateIgnoresSecrets() async throws {
        let paths = try makePaths()
        let clock = fixedClock()
        let env = try AppEnvironment.open(makeOptions(paths: paths, clock: clock))
        let today = env.calendar.workDate(of: clock.now())
        let old = env.calendar.adding(days: -300, to: today)
        _ = try env.tasks.captureMemo(body: "일반 기록", workDate: old)
        XCTAssertEqual(try env.repo.earliestRecordedWorkDate(), old)

        try await env.vaultSession.unlock(reason: "테스트")
        _ = try env.vaultSession.create(title: "초기 Secret", groupName: nil,
                                        rows: [SecretRowInput(key: "비밀", value: "값")])
        // Secret은 별도 vault DB에만 저장되므로 일반 기록 경계는 변하지 않는다.
        XCTAssertEqual(try env.repo.earliestRecordedWorkDate(), old)
    }
}
