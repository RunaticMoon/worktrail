import XCTest
@testable import WorkLogCore

/// Cycle 10 알림 업무 전환의 한글 IME 조합 대기 경로와 Secret 복사 안내 문구 정리 회귀 검사.
///
/// App 타깃은 이 테스트 타깃에서 직접 import할 수 없으므로, 저장소의 기존 소스 구조
/// 검사 방식(DayUIUXPolishTests, SettingsUIUXPolishTests)과 동일하게 앱 소스를 읽어
/// 최소 불변식을 확인한다. 실제 Mac 알림 클릭·창 활성화·한글 IME 조합은 별도 화면
/// 검증으로 구분하며, 이 테스트는 화면 없는 가짜 편집기 기반 헤드리스 검사
/// (`scripts/maclab/task-navigation-check.swift` G1~G4)를 대신하지 않는다.
final class TaskNotificationNavigationPolishTests: XCTestCase {
    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        let url = repositoryRoot.appendingPathComponent(relativePath)
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(String(data: data, encoding: .utf8), "\(relativePath)를 UTF-8로 읽지 못했습니다")
    }

    private func block(_ text: String, from marker: String, to nextMarker: String) throws -> String {
        let start = try XCTUnwrap(text.range(of: marker), "\(marker) 선언을 찾지 못했습니다")
        let end = try XCTUnwrap(text.range(of: nextMarker, range: start.upperBound..<text.endIndex),
                                "\(nextMarker) 경계를 찾지 못했습니다")
        return String(text[start.lowerBound..<end.lowerBound])
    }

    func testTaskEditorCompositionProbeCoversEveryMainWindowAndSheetChain() throws {
        let appController = try source("Sources/WorkLogApp/AppController.swift")
        let keyboard = try source("Sources/WorkLogApp/KeyboardNavigation.swift")
        let detail = try source("Sources/WorkLogApp/TaskDetailScreen.swift")
        let editingSheets = try source("Sources/WorkLogApp/TaskEditingSheets.swift")

        XCTAssertTrue(keyboard.contains("@MainActor func worklogMainWindowChainHasMarkedText() -> Bool"))
        let chainProbe = try block(keyboard,
                                   from: "@MainActor func worklogMainWindowChainHasMarkedText() -> Bool {",
                                   to: "/// Shortcuts that must work")
        XCTAssertFalse(chainProbe.contains("worklogHasMarkedText"),
                       "메인 창 체인 밖의 키 창·패널 조합이 업무 편집 동작을 막으면 안 된다")
        XCTAssertFalse(chainProbe.contains("NSApp.keyWindow"),
                       "키 창 상태와 무관하게 메인 창과 첨부 시트 체인만 검사한다")
        XCTAssertTrue(chainProbe.contains("for main in NSApp.windows where main.accessibilityIdentifier() == AppController.mainWindowAccessibilityIdentifier"),
                      "알림 활성화 중 keyWindow가 nil이어도 모든 메인 창을 확인한다")
        XCTAssertTrue(chainProbe.contains("while let current = window"))
        XCTAssertTrue(chainProbe.contains("(current.firstResponder as? NSTextInputClient)?.hasMarkedText() == true"))
        XCTAssertTrue(chainProbe.contains("window = current.attachedSheet"),
                      "업무 상세와 중첩 편집창을 포함한 첨부 시트 체인을 확인한다")

        let controllerProbe = try block(appController,
                                        from: "private var taskEditorHasMarkedText: Bool {",
                                        to: "private func waitForCompositionThenResume()")
        XCTAssertTrue(controllerProbe.contains("markedTextOverrideForChecks"),
                      "헤드리스 검사용 DEBUG override를 유지한다")
        XCTAssertTrue(controllerProbe.contains("return worklogMainWindowChainHasMarkedText()"),
                      "업무 전환은 공용 조합 판정을 쓴다")

        let detailProbe = try block(detail, from: "private var hasMarkedText: Bool {", to: "private func statusActions")
        XCTAssertTrue(detailProbe.contains("worklogMainWindowChainHasMarkedText()"),
                      "업무 상세의 저장·닫기·체크리스트 가드도 같은 판정을 쓴다")
        let sheetProbe = try block(editingSheets, from: "private var taskEditorHasMarkedText: Bool {",
                                   to: "#endif")
        XCTAssertTrue(sheetProbe.contains("worklogMainWindowChainHasMarkedText()"),
                      "중첩 업무 편집창의 저장·취소 가드도 같은 판정을 쓴다")

        let keyWindowOnly = "(NSApp.keyWindow?.firstResponder as? NSTextInputClient)?.hasMarkedText() == true"
        for (name, text) in [("AppController.swift", appController),
                             ("TaskDetailScreen.swift", detail),
                             ("TaskEditingSheets.swift", editingSheets)] {
            XCTAssertFalse(text.contains(keyWindowOnly),
                           "\(name)가 keyWindow만 확인하면 알림 활성화 중 조합을 놓칠 수 있다")
        }
    }

    func testNotificationNavigationDefersCompositionAndResumesThroughSharedPath() throws {
        let appController = try source("Sources/WorkLogApp/AppController.swift")
        let roots = try source("Sources/WorkLogApp/AppRootView.swift")
        let sheets = try source("Sources/WorkLogApp/TaskEditingSheets.swift")

        let openTask = try block(appController, from: "func openTask(_ id: String", to: "func cancelTaskNavigation()")
        XCTAssertTrue(openTask.contains("guard pendingTaskNavigation == nil, deferredTaskNavigation == nil, let taskDetail else { return }"),
                      "확인 대기·보류 중에는 첫 요청을 유지한다")
        XCTAssertTrue(openTask.contains("if taskEditorIsPresented || taskEditorHasMarkedText {"))
        XCTAssertTrue(openTask.contains("if deferredTaskNavigation == nil { deferredTaskNavigation = (id, asOf) }"),
                      "반복 알림은 첫 대기 대상을 유지한다")
        XCTAssertTrue(openTask.contains("if taskEditorHasMarkedText { waitForCompositionThenResume() }"),
                      "조합 중이면 조합 종료 대기를 시작한다")
        let loadIndex = try XCTUnwrap(openTask.range(of: "taskDetail.load(taskId: id, asOf: asOf)")?.lowerBound)
        let deferIndex = try XCTUnwrap(openTask.range(of: "if taskEditorIsPresented || taskEditorHasMarkedText {")?.lowerBound)
        XCTAssertLessThan(deferIndex, loadIndex, "조합 확인 전에 업무를 바꾸지 않는다")

        let waiter = try block(appController, from: "private func waitForCompositionThenResume()",
                               to: "func openTask(_ id: String")
        XCTAssertTrue(waiter.contains("guard taskNavigationWait == nil else { return }"),
                      "대기 작업은 하나만 둔다")
        XCTAssertTrue(waiter.contains("while !Task.isCancelled && self?.taskEditorHasMarkedText == true"))
        XCTAssertTrue(waiter.contains("try await Task.sleep(for: .milliseconds(100))"))
        XCTAssertTrue(waiter.contains("self?.taskNavigationWait = nil"))
        XCTAssertTrue(waiter.contains("self?.resumeDeferredTaskNavigation()"))

        let resume = try block(appController, from: "private func resumeDeferredTaskNavigation()",
                               to: "func discardInputAndNavigateTask()")
        XCTAssertTrue(resume.contains("guard !taskEditorIsPresented, deferredTaskNavigation != nil else { return }"))
        XCTAssertTrue(resume.contains("if taskEditorHasMarkedText { waitForCompositionThenResume(); return }"),
                      "편집창이 닫힌 뒤에도 조합 중이면 대기를 이어 간다")
        XCTAssertTrue(resume.contains("deferredTaskNavigation = nil\n        openTask(request.id, asOf: request.asOf)"),
                      "첫 대기 요청을 소비한 뒤 공통 업무 열기 경로로 재진입한다")

        let closeTask = try block(appController, from: "func closeTask()", to: "func setTaskEditorPresented")
        XCTAssertTrue(closeTask.contains("taskNavigationWait?.cancel(); taskNavigationWait = nil"))
        XCTAssertTrue(closeTask.contains("deferredTaskNavigation = nil"),
                      "업무 상세를 닫으면 대기 요청과 작업을 정리한다")

        let registrations = try block(appController, from: "private func clearRegistrations()",
                                      to: "func refresh()")
        XCTAssertTrue(registrations.contains("taskNavigationWait?.cancel(); taskNavigationWait = nil"))
        XCTAssertTrue(registrations.contains("deferredTaskNavigation = nil"),
                      "재시작 시 남은 대기 요청과 작업을 정리한다")

        XCTAssertTrue(appController.contains("self?.activateMainWindow(); self?.openTask(id)"),
                      "알림 클릭은 기존 메인 창을 활성화한 뒤 공통 업무 열기 경로를 쓴다")
        XCTAssertTrue(roots.contains(".sheet(isPresented: Binding(get: { controller.selectedTaskId != nil },"),
                      "업무 상세는 메인 창의 첨부 시트로 열린다")
        XCTAssertTrue(roots.contains("onEditorPresentationChanged: controller.setTaskEditorPresented"),
                      "중첩 편집창 표시 상태를 공통 전환 경로에 전달한다")
        XCTAssertTrue(sheets.contains("guard !taskEditorHasMarkedText else { return }"),
                      "중첩 편집창 저장은 조합 중 실행하지 않는다")
        XCTAssertTrue(sheets.contains("Button(\"취소\") { if !taskEditorHasMarkedText { dismiss() } }"),
                      "중첩 편집창 취소도 조합 중에는 닫지 않는다")
    }

    func testNotificationClickUsesProductionCallbackAndSharedOpenPath() throws {
        let scheduler = try source("Sources/WorkLogApp/TaskNotificationScheduler.swift")
        let fixture = try source("Sources/WorkLogApp/UITestFixture.swift")

        XCTAssertTrue(scheduler.contains("if response.actionIdentifier == UNNotificationDefaultActionIdentifier,"))
        XCTAssertTrue(scheduler.contains("let taskID = response.notification.request.content.userInfo[\"taskID\"] as? String"))
        XCTAssertTrue(scheduler.contains("Task { @MainActor [weak self] in self?.onOpenTask?(taskID) }"),
                      "실제 OS 알림 응답이 운영 onOpenTask 콜백으로 전달된다")
        XCTAssertTrue(fixture.contains("guard let callback = controller?.taskNotifications?.onOpenTask else { return }"),
                      "가짜 콜백 검사도 같은 운영 onOpenTask 경로를 호출한다")
    }

    private func temporaryEnvironment(clipboardClearSeconds: Int) throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskNotificationNavigationPolish-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        var settings = AppSettings()
        settings.aiEnabled = false
        settings.clipboardClearSeconds = clipboardClearSeconds
        let paths = AppPaths(dataRoot: root.appendingPathComponent("data", isDirectory: true),
                             backupRoot: root.appendingPathComponent("backups", isDirectory: true))
        try SettingsStore(fileURL: paths.settingsFile).save(settings)
        return try AppEnvironment.open(AppEnvironmentOptions(
            paths: paths, keyStore: InMemoryVaultKeyStore(), authenticator: MockDeviceAuthenticator(),
            pasteboard: InMemoryPasteboard(), aiProvider: nil,
            clock: FixedClock(Date(timeIntervalSince1970: 1_700_000_000)), ids: SequentialIDGenerator()))
    }

    @MainActor func testSecretCopyFeedbackUsesConfiguredDelayAndNeverEchoesKeyOrValue() async throws {
        let environment = try temporaryEnvironment(clipboardClearSeconds: 45)
        let canaryKey = "FAKE_COPY_POLISH_KEY_CANARY"
        let canaryValue = "FAKE_COPY_POLISH_VALUE_CANARY"
        let model = SecretsModel(environment: environment)
        await model.unlock()
        let metadata = try environment.vaultSession.create(
            title: "가짜 복사 문구 검증용 Secret", groupName: "가짜 그룹",
            rows: [SecretRowInput(key: canaryKey, value: canaryValue)])
        model.open(metadata)
        let row = try XCTUnwrap(model.rows.first)

        model.copyRow(row)

        XCTAssertEqual(model.message, "복사했습니다. 45초 후 같은 복사 항목이 남아 있을 때만 지웁니다.",
                       "복사 안내는 설정한 클립보드 지우기 시간을 반영한다")
        XCTAssertFalse(model.message?.contains(canaryKey) == true,
                       "복사 안내에 Secret key가 들어가면 안 된다")
        XCTAssertFalse(model.message?.contains(canaryValue) == true,
                       "복사 안내에 Secret 값이 들어가면 안 된다")
    }

    func testUIFlowSecretCopyFeedbackMatchesModelWording() throws {
        let flows = try source("docs/ux-flows.md")
        let verification = try source("docs/ux-verification.md")

        XCTAssertTrue(flows.contains("복사 피드백 \"복사했습니다. N초 후 같은 복사 항목이 남아 있을 때만 지웁니다.\"(N은 설정한 클립보드 지우기 시간, 기본 120초. 값·key 미표시)."),
                      "ux-flows §3.8이 실제 복사 피드백 문구·조건과 일치해야 한다")
        XCTAssertFalse(flows.contains("‘key’ 값을 복사했습니다"),
                       "구형 예시 문구가 남아 있으면 안 된다")
        XCTAssertTrue(verification.contains("정리된 차이:"),
                      "ux-verification의 복사 문구 차이 기록을 정리 상태로 갱신한다")
        XCTAssertFalse(verification.contains("알려진 차이:"),
                       "정리된 문구 차이를 미해결로 남기지 않는다")
    }
}
