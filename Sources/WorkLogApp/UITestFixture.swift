#if os(macOS) && DEBUG
import Foundation
import UserNotifications
import WorkLogCore

final class FixtureServiceCredentials: ServiceCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    func read(account: String) throws -> String? { lock.lock(); defer { lock.unlock() }; return values[account] }
    func write(_ credential: String, account: String) throws { lock.lock(); defer { lock.unlock() }; values[account] = credential }
    func delete(account: String) throws { lock.lock(); defer { lock.unlock() }; values[account] = nil }
}

struct FixtureActivityTransport: ChatGPTHTTPTransport {
    func send(_ request: URLRequest) async throws -> ChatGPTHTTPResponse {
        throw WorkLogError.validation("화면 검증에서는 네트워크에 연결하지 않습니다.")
    }
}

/// Explicit debug launches use a fresh disposable workspace and fake authentication.
/// This branch must run before opening standard paths, Keychain, or an AI provider.
@MainActor
enum UITestFixture: String {
    case empty, few, many

    static func requested(arguments: [String] = ProcessInfo.processInfo.arguments) throws -> UITestFixture? {
        guard let index = arguments.firstIndex(of: "--ui-test-fixture") else { return nil }
        guard arguments.indices.contains(index + 1), let fixture = UITestFixture(rawValue: arguments[index + 1]) else {
            throw WorkLogError.validation("UI 테스트 데이터는 empty, few, many 중에서 선택하세요.")
        }
        return fixture
    }

    /// Opt-in, synthetic OS notifications for the task-navigation regression.
    /// A fresh launch checks one response, avoiding timing dependencies between alerts.
    /// This cannot run in the production bundle or outside the disposable fixture.
    static func prepareTaskNotificationCheck(controller: AppController) async throws {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--ui-test-task-notification") else { return }
        guard arguments.filter({ $0 == "--ui-test-task-notification" }).count == 1,
              arguments.indices.contains(index + 1),
              ["cancel", "discard", "same"].contains(arguments[index + 1]),
              try requested(arguments: arguments) == .many,
              Bundle.main.bundleIdentifier == "dev.worklog.TaskNavigationReview",
              let environment = controller.environment, let model = controller.taskDetail,
              environment.options.paths.dataRoot.deletingLastPathComponent().lastPathComponent.hasPrefix("WorkLog-UI-many-") else {
            throw WorkLogError.validation("알림 검증은 전용 가짜 데이터 리뷰 앱에서만 실행합니다.")
        }
        let mode = arguments[index + 1]
        let dispatchIndex = arguments.firstIndex(of: "--ui-test-task-notification-dispatch")
        let usesCallback = dispatchIndex != nil
        if let dispatchIndex {
            guard arguments.filter({ $0 == "--ui-test-task-notification-dispatch" }).count == 1,
                  arguments.indices.contains(dispatchIndex + 1), arguments[dispatchIndex + 1] == "callback",
                  ["/tmp/worktrail-issue-52-review", "/private/tmp/worktrail-issue-52-review"].contains(
                    Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath().path) else {
                throw WorkLogError.validation("가짜 알림 콜백 검증 인자가 올바르지 않습니다.")
            }
        }
        let tasks = try environment.repo.tasks()
        guard let taskA = tasks.first(where: { $0.title == "여러 프로젝트에 함께 적용하는 배포 파이프라인 개선과 긴 한국어 업무명 표시·줄바꿈 검증" }),
              let taskB = tasks.first(where: { $0.title == "검색 결과에서 원문을 확인하고 입력하던 검색 조건으로 돌아오는 흐름 점검" }) else {
            throw WorkLogError.validation("알림 검증용 업무가 없습니다.")
        }
        let center = UNUserNotificationCenter.current()
        if !usesCallback {
            let settings = await center.notificationSettings()
            var authorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            if settings.authorizationStatus == .notDetermined {
                do { authorized = try await center.requestAuthorization(options: [.alert]) }
                catch {
                    throw WorkLogError.validation("가짜 알림 권한 요청 실패 (코드 \((error as NSError).code))")
                }
            }
            guard authorized else {
                throw WorkLogError.validation("가짜 업무 알림 검증을 위한 알림 권한이 없습니다.")
            }
            // Only these review-bundle identifiers are removed. Never enumerate or
            // modify other notifications, and keep the production reminder prefix separate.
            let identifiers = ["cancel", "discard", "same"].map { "worklog.ui-test.task-navigation.\($0)" }
            center.removePendingNotificationRequests(withIdentifiers: identifiers)
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
        await Task.yield()
        controller.openTask(taskA.id)
        guard model.detail?.task.id == taskA.id,
              let project = model.detail?.projects.first(where: { $0.project.name == "공통 플랫폼" })?.project else {
            throw WorkLogError.validation("알림 검증용 업무 상세를 열지 못했습니다.")
        }
        model.activityText = "WorkLog issue 52 synthetic activity for task A"
        model.checklistText = "WorkLog issue 52 synthetic checklist for task A"
        model.workDate = WorkDate("2026-10-09")!
        model.activityProjectId = project.id
        model.statusNote = "WorkLog issue 52 synthetic reason for task A"
        let targetID = mode == "same" ? taskA.id : taskB.id
        if usesCallback {
            // A separately requested fallback for hosts rejecting review-bundle
            // notifications. Reuse the production callback; never label this an OS click.
            guard controller.taskNotifications?.onOpenTask != nil else {
                throw WorkLogError.validation("가짜 알림 콜백이 준비되지 않았습니다.")
            }
            let evidenceURL = Bundle.main.bundleURL.deletingLastPathComponent()
                .appendingPathComponent("notification-callback-\(ProcessInfo.processInfo.processIdentifier).json")
            try Data("{\"callbackInvoked\":false}".utf8).write(to: evidenceURL, options: .atomic)
            Task { @MainActor [weak controller] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let callback = controller?.taskNotifications?.onOpenTask else { return }
                callback(targetID)
                let evidence: [String: Any] = ["callbackInvoked": true, "mode": mode, "target": mode == "same" ? "A" : "B"]
                try? JSONSerialization.data(withJSONObject: evidence).write(to: evidenceURL, options: .atomic)
            }
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "WorkLog issue 52 \(mode) fixture"
        content.body = "가짜 업무 알림 · 실제 기록을 사용하지 않습니다."
        content.userInfo = ["taskID": targetID]
        do {
            try await center.add(UNNotificationRequest(
                identifier: "worklog.ui-test.task-navigation.\(mode)", content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 20, repeats: false)))
        } catch {
            throw WorkLogError.validation("가짜 알림 예약 실패 (코드 \((error as NSError).code))")
        }
    }

    func makeEnvironment() async throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkLog-UI-\(rawValue)-\(UUIDGenerator().make())", isDirectory: true)
        let paths = AppPaths(dataRoot: root.appendingPathComponent("data", isDirectory: true),
                             backupRoot: root.appendingPathComponent("backups", isDirectory: true))
        var settings = AppSettings()
        settings.aiEnabled = false
        try SettingsStore(fileURL: paths.settingsFile).save(settings)
        // Public sample model metadata exercises settings pickers without contacting Codex.
        // Use a fixture document so the same launcher also compiles with older UI baselines.
        let profileFixture = #"{"profiles":{},"models":[{"id":"gpt-6-luna","title":"GPT-6 Luna · 검증용","isDefault":false,"supportedEfforts":["low","medium","high"],"defaultEffort":"medium"},{"id":"gpt-6.1-sol","title":"GPT-6.1 Sol · 검증용","isDefault":true,"supportedEfforts":["low","medium","high","xhigh"],"defaultEffort":"medium"}]}"#
        try Data(profileFixture.utf8).write(to: paths.dataRoot.appendingPathComponent("ai-task-profiles.json"), options: .atomic)
        let today = WorkDate("2026-10-10")!
        let clock = FixedClock(WorkCalendar().startOfDay(today).addingTimeInterval(10 * 60 * 60))
        let environment = try AppEnvironment.open(AppEnvironmentOptions(
            paths: paths, keyStore: InMemoryVaultKeyStore(), authenticator: MockDeviceAuthenticator(),
            pasteboard: SystemPasteboard(), aiProvider: nil, clock: clock,
            ids: SequentialIDGenerator(prefix: "ui-fixture")))
        _ = try environment.templates.seedDefaults()
        if self != .empty {
            try seedRecords(in: environment, today: today)
            try await seedVault(in: environment)
            try await seedReports(in: environment, today: today)
        }
        return environment
    }

    private func seedRecords(in environment: AppEnvironment, today: WorkDate) throws {
        let prior = WorkDate("2026-09-30")!
        let week = environment.periods.weekStart(containing: today)
        let names = ["공통 플랫폼", "고객 경험 개선", "대중교통 길찾기", "운영 도구"]
        let titles = [
            "여러 프로젝트에 함께 적용하는 배포 파이프라인 개선과 긴 한국어 업무명 표시·줄바꿈 검증",
            "검색 결과에서 원문을 확인하고 입력하던 검색 조건으로 돌아오는 흐름 점검",
            "배포 전 회귀 테스트와 운영 문서 정리",
            "팀 검토 의견을 반영한 오류 안내 문구 개선",
            "다음 분기 운영 도구 접근성 검토"
        ]
        let statuses: [TaskStatus] = [.inProgress, .planned, .completed, .onHold, .cancelled]
        let taskCount = self == .many ? 32 : 3
        for index in 0..<taskCount {
            let isShared = index % 4 == 0
            let task = try environment.tasks.createTask(
                title: titles[index % titles.count] + (index >= titles.count ? " · 검토 \(index + 1)" : ""),
                initialStatus: statuses[index % statuses.count], workDate: prior,
                dueOn: index % 2 == 0 ? environment.calendar.adding(days: index % 4, to: today) : nil,
                projectNames: isShared ? names : [names[index % names.count]],
                trackingMode: isShared ? .perProject : .shared,
                tagNames: index % 2 == 0 ? ["검증", "업무흐름"] : ["문서"],
                checklist: index == 0 ? ["작은 창에서 긴 업무명 확인", "프로젝트별 적용 확인", "운영 문서에 결과 기록"] : [],
                note: "지난주 검토한 가짜 업무 기록입니다. 원문과 상태를 구분해 확인합니다.",
                links: index == 0 ? ["https://example.invalid/worklog/ui-fixture"] : [])
            _ = try environment.tasks.addActivity(taskId: task.id,
                body: "지난주 진행 기록 \(index + 1): 문제를 재현하고 변경 내용을 검토했습니다.", workDate: prior)
            _ = try environment.tasks.addActivity(taskId: task.id,
                body: "오늘 진행 기록 \(index + 1): 긴 한국어 본문에서도 작업 결과와 다음 확인 항목을 읽을 수 있는지 확인합니다.\n추가 확인: 작은 창의 버튼과 줄바꿈.",
                workDate: today)
            if index == 0 {
                _ = try environment.tasks.addActivity(taskId: task.id, body: """
                    ## 배포 검증 **“1차 통과”**했습니다
                    - [x] `deploy.sh` 재시도 확인
                    - [ ] 운영 문서 갱신

                    | 환경 | 결과 |
                    | --- | --- |
                    | 스테이징 | **정상** |
                    | 운영 | 대기 |

                    참고: https://example.invalid/worklog/deploy
                    """, workDate: today)
                if let item = try environment.repo.checklistItems(taskId: task.id).first {
                    try environment.tasks.setChecklistItem(itemId: item.id, done: true, workDate: today)
                }
                if let project = try environment.repo.taskProjects(taskId: task.id).first {
                    try environment.tasks.changeProjectStatus(taskId: task.id, projectId: project.projectId,
                                                               kind: .completed, workDate: today)
                }
            }
        }
        let memoCount = self == .many ? 36 : 2
        for index in 0..<memoCount {
            _ = try environment.tasks.captureMemo(
                body: "검증 메모 \(index + 1) · 업무 도중 빠르게 기록한 내용\n첫 번째 관찰: 검색 결과와 원문을 바로 연결할 수 있어야 합니다.\n두 번째 관찰: 화면 크기가 달라도 긴 한국어 문장이 잘리지 않아야 합니다.",
                workDate: today, projectNames: [names[index % names.count]], tagNames: ["검증"])
        }
        // Source classification must come from the import relation, never this prefix.
        _ = try environment.tasks.captureMemo(
            body: "[GitHub Enterprise] 사용자가 직접 작성한 메모입니다.\n출처 이름이 있어도 자동 수집 기록은 아닙니다.",
            workDate: today)
        try seedSourceActivities(in: environment, today: today)
        let meetingService = MeetingService(repo: environment.repo)
        _ = try meetingService.create(title: "가짜 제품 회의 · 로컬 전사 검증", workDate: today,
            transcript: "다음 주 화요일에 회의록 기능을 검토하기로 했습니다. 화면 검증과 원문 보존을 확인합니다.",
            notes: "직접 메모: 실제 음성이 아닌 UI 검증용 데이터입니다.")
        // 2026-10-10 is a Saturday and the fixture clock is 10:00, so the first preset is due.
        let presets = MeetingPresetService(repo: environment.repo)
        try presets.save(name: "주간 제품 회의", content: .init(participants: ["가짜 참석자"], agenda: "진행 상황 점검",
            notes: "결정:\n할 일:"), schedule: .init(weekdays: [6], startMinute: 605))
        try presets.save(name: "일대일 미팅", content: .init(
            application: .init(bundleID: "dev.worklog.not-running", name: "가짜 회의 앱")))
        _ = try environment.tasks.captureMemo(body: "지난주 회의 메모\n실제로 수행한 내용과 다음 주 계획은 따로 표시하기로 했습니다.",
                                              workDate: prior, projectNames: [names[0]], tagNames: ["회의"])
        let candidates = try environment.plans.generateCandidates(weekStart: week)
        let selected = candidates.filter { $0.scopeType == .wholeTask }.prefix(2).map(\.id)
        _ = try environment.plans.confirm(weekStart: week, itemIds: selected)
    }

    private func seedSourceActivities(in environment: AppEnvironment, today: WorkDate) throws {
        let morning = environment.calendar.startOfDay(today).addingTimeInterval(9 * 60 * 60)
        let detail = (1...12).map { "수집 원문 \($0): 실제 회사 기록이 아닌 화면 검증용 설명입니다. 긴 본문은 상세에서만 확인합니다." }.joined(separator: "\n")
        var github = ActivityConnection(source: .github)
        github.baseURL = "https://github.example.invalid"
        github.account = "fixture-user"
        _ = try environment.repo.importActivities([
            ImportedActivity(id: "fixture-github-pr-77", occurredAt: morning,
                title: "fixture-org/worktrail PR #77: 출처별 활동 화면 구분", detail: "PR merged\n\(detail)",
                url: "https://github.example.invalid/fixture-org/worktrail/pull/77",
                display: .init(kind: .githubPullRequest, repository: "fixture-org/worktrail",
                    title: "출처별 활동 화면 구분", number: 77, action: "merged")),
            ImportedActivity(id: "fixture-github-push", occurredAt: morning.addingTimeInterval(15 * 60),
                title: "fixture-org/worktrail push", detail: "refs/heads/main · push\n\(detail)",
                url: "https://github.example.invalid/fixture-org/worktrail/commit/fixture77",
                display: .init(kind: .githubPush, repository: "fixture-org/worktrail", action: "push",
                    branch: "main", commitCount: 3))
        ], connection: github)
        var jira = ActivityConnection(source: .jira)
        jira.baseURL = "https://jira.example.invalid"
        jira.account = "fixture@example.invalid"
        _ = try environment.repo.importActivities([
            ImportedActivity(id: "fixture-jira-transition-77", occurredAt: morning.addingTimeInterval(30 * 60),
                title: "PROJECT-77: 처리 대기열 개선", detail: "status: 진행 중 → 완료\n\(detail)",
                url: "https://jira.example.invalid/browse/PROJECT-77",
                display: .init(kind: .jiraTransition, title: "처리 대기열 개선", issueKey: "PROJECT-77",
                    statusFrom: "진행 중", statusTo: "완료", changedFields: ["status"])),
            ImportedActivity(id: "fixture-jira-worklog-78", occurredAt: morning.addingTimeInterval(45 * 60),
                title: "PROJECT-78: 작업 시간 정리", detail: "작업 시간 기록: 90분\n\(detail)",
                url: "https://jira.example.invalid/browse/PROJECT-78",
                display: .init(kind: .jiraWorklog, title: "작업 시간 정리", issueKey: "PROJECT-78",
                    durationSeconds: 90 * 60))
        ], connection: jira)
        var agent = ActivityConnection(source: .agent)
        agent.baseURL = "https://agent.example.invalid"
        agent.account = "fixture-user"
        _ = try environment.repo.importActivities((1...2).map { index in
            ImportedActivity(id: "fixture-agent-\(index)", occurredAt: morning.addingTimeInterval(Double(45 + index * 5) * 60),
                title: "fixture-folder-\(index): 재시도 처리 정리 \(index)", detail: detail, url: "",
                display: .init(kind: .agentSession, repository: "fixture-folder-\(index)", title: "재시도 처리 정리 \(index)"))
        }, connection: agent)
    }

    private func seedVault(in environment: AppEnvironment) async throws {
        try await environment.vaultSession.unlock(reason: "가짜 UI 테스트 데이터 준비")
        defer { environment.vaultSession.lock(.manual) }
        let rowCount = self == .many ? 25 : 4
        let rows = (1...rowCount).map { index in
            SecretRowInput(key: "  DEMO_SETTING_\(index)  ", value: "  fake-ui-only-value-\(index)  ")
        }
        let metadata = try environment.vaultSession.create(title: "가짜 개발 환경 설정", groupName: "UI 검증 전용", rows: rows)
        if let first = try environment.vaultSession.currentRows(secretId: metadata.id).first {
            _ = try environment.vaultSession.save(secretId: metadata.id, changes: SecretChangeSet(upserts: [
                SecretRowInput(id: first.id, key: first.key, value: "fake-ui-only-updated")
            ]))
        }
        if self == .many {
            for index in 1...7 {
                _ = try environment.vaultSession.create(title: "가짜 서비스 설정 \(index)", groupName: "UI 검증 전용",
                    rows: [SecretRowInput(key: "DEMO_ENDPOINT", value: "https://example.invalid/service/\(index)")])
            }
        }
        let trashed = try environment.vaultSession.create(title: "가짜 휴지통 항목", groupName: "UI 검증 전용",
            rows: [SecretRowInput(key: "DEMO_REMOVED", value: "fake-ui-only-removed")])
        try environment.vaultSession.moveToTrash(secretId: trashed.id)
    }

    private func seedReports(in environment: AppEnvironment, today: WorkDate) async throws {
        _ = try await environment.reports.generateSubmission(
            reportDate: environment.periods.weekStart(containing: today), mode: .userRequested, useAI: false)
        for type in [PeriodType.daily, .weekly, .monthly, .quarterly] {
            _ = try await environment.reports.generatePerformance(periodType: type, containing: today,
                                                                  mode: .userRequested, useAI: false)
        }
        let (period, _) = try environment.evaluationPeriods.create(start: WorkDate("2026-09-01")!, endInclusive: today)
        _ = try await environment.reports.generateEvaluation(periodId: period.id, mode: .userRequested, useAI: false)
    }
}
#endif
