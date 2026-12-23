import XCTest
@testable import WorkLogCore

/// 성과 질문 상태 문구: 원시 영어 상태값 대신 한국어 라벨을 보여준다.
final class QuizModelStatusTests: XCTestCase {
    private var roots: [URL] = []
    private let monday = WorkDate("2026-10-05")!
    private let prior = WorkDate("2026-09-30")!

    override func tearDown() {
        for root in roots { try? FileManager.default.removeItem(at: root) }
        roots = []; super.tearDown()
    }

    private func environment(provider: AIProvider? = nil, aiEnabled: Bool = true) throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuizModelStatusTests-\(UUID().uuidString)")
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

    // MARK: - 상태 라벨 매핑

    @MainActor func testJobStatusLabelsCoverAllCasesInKorean() async {
        let expected: [(AIJobStatus, String)] = [
            (.queued, "대기 중"),
            (.running, "실행 중"),
            (.succeeded, "완료"),
            (.failed, "실패"),
            (.blockedAuth, "인증 필요"),
            (.blockedPolicy, "정책 제한"),
            (.cancelled, "취소됨"),
        ]
        for (status, label) in expected {
            let mapped = QuizModel.jobStatusLabel(status)
            XCTAssertEqual(mapped, label, "\(status.rawValue) 라벨")
            XCTAssertFalse(mapped.contains { $0.isASCII && $0.isLetter }, "\(status.rawValue) 라벨에 영어 문자가 없어야 한다")
            XCTAssertFalse(mapped.contains(status.rawValue), "\(status.rawValue) 원시 상태값이 노출되면 안 된다")
        }
    }

    // MARK: - 생성 실패 문구에 한국어 상태 표시

    @MainActor func testGenerateUsesKoreanJobStatusWhenAuthBlocked() async throws {
        let provider = MockAIProvider()
        provider.accountState = .loggedOut
        provider.failure = AIProviderError(.notLoggedIn, "로그인 필요")
        let env = try environment(provider: provider)
        let task = try env.tasks.createTask(title: "성과 대상", initialStatus: .inProgress, workDate: prior)
        _ = try env.tasks.addActivity(taskId: task.id, body: "검증 근거", workDate: prior)

        let quiz = QuizModel(environment: env)
        XCTAssertTrue(quiz.canGenerate)
        await quiz.generate(reportDate: monday)

        XCTAssertEqual(quiz.message, "질문 생성 상태: 인증 필요. 설정에서 AI 로그인 또는 API 키를 확인하세요.")
        XCTAssertFalse(quiz.message?.contains("blocked_auth") ?? true, "원시 상태값이 노출되면 안 된다")
        XCTAssertTrue(quiz.questions.isEmpty)
    }
}
