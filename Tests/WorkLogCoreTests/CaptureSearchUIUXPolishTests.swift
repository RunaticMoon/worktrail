import XCTest
@testable import WorkLogCore

/// Cycle 9 빠른 입력·검색 패널 UI 정리 회귀 검사.
///
/// App 타깃은 이 테스트 타깃에서 직접 import할 수 없으므로, 기존 저장소의
/// 소스 구조 검사 방식(MeetingUIUXPolishTests, AcceptanceGapTests)과 동일하게
/// 앱 소스를 읽어 최소 불변식을 확인한다. 렌더링·VoiceOver 발화·실제 대비는
/// 별도 macOS 화면 검증으로 구분한다.
final class CaptureSearchUIUXPolishTests: XCTestCase {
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

    private func captureSearchSources() throws -> [(String, String)] {
        try [
            ("CapturePanel.swift", source("Sources/WorkLogApp/CapturePanel.swift")),
            ("CaptureTokenPicker.swift", source("Sources/WorkLogApp/CaptureTokenPicker.swift")),
            ("SearchPanel.swift", source("Sources/WorkLogApp/SearchPanel.swift")),
            ("SearchScreen.swift", source("Sources/WorkLogApp/SearchScreen.swift")),
            ("SearchSecretScope.swift", source("Sources/WorkLogApp/SearchSecretScope.swift")),
            ("SecretCaptureView.swift", source("Sources/WorkLogApp/SecretCaptureView.swift")),
        ]
    }

    func testCaptureAndSearchWarningsHonorIncreasedContrastWithoutRawSemanticColors() throws {
        let files = try captureSearchSources()
        for (name, text) in files {
            for raw in [".foregroundStyle(.orange)", ".foregroundStyle(.red)",
                        ".foregroundStyle(.green)", ".foregroundStyle(.secondary)"] {
                XCTAssertFalse(text.contains(raw), "\(name)에 대비 높이기·테마를 무시하는 \(raw)가 남아 있음")
            }
        }
        let capture = try source("Sources/WorkLogApp/CapturePanel.swift")
        let search = try source("Sources/WorkLogApp/SearchScreen.swift")
        let secretScope = try source("Sources/WorkLogApp/SearchSecretScope.swift")

        XCTAssertTrue(capture.contains("struct CaptureWarningLabel"))
        XCTAssertTrue(capture.contains("@Environment(\\.colorSchemeContrast) private var contrast"))
        XCTAssertTrue(capture.contains("contrast == .increased ? WorkLogTheme.text : tone.color"))
        XCTAssertTrue(capture.contains("CaptureWarningLabel(message: warning)"))
        XCTAssertTrue(capture.contains("CaptureWarningLabel(message: \"저장하지 못했습니다 · 입력은 그대로 있습니다\")"))
        XCTAssertTrue(capture.contains("CaptureWarningLabel(message: \"날짜를 YYYY-MM-DD 형식으로 입력하세요.\", font: .caption)"))
        XCTAssertTrue(search.contains("contrast == .increased ? WorkLogTheme.text : WorkLogTheme.accent"),
                      "검색 결과 선택 표시는 대비 높이기에서 라벨 색 경계를 함께 쓴다")
        XCTAssertTrue(secretScope.contains("WorkLogTheme.outlineColor(for: contrast)"))
        XCTAssertTrue(secretScope.contains("contrast == .increased ? WorkLogTheme.text : WorkLogTheme.accent"))
    }

    func testCaptureAndSearchNarrowLayoutsWrapAndUseFlexiblePopovers() throws {
        let files = try captureSearchSources()
        for (name, text) in files {
            for fixed in [".frame(width: 400)", ".frame(width: 420)", ".frame(width: 340)",
                          ".frame(width: 360)", ".frame(width: 540)"] {
                XCTAssertFalse(text.contains(fixed), "\(name)에 좁은 폭에서 잘리는 고정 폭 \(fixed)가 남아 있음")
            }
        }
        let capture = try source("Sources/WorkLogApp/CapturePanel.swift")
        let tokenPicker = try source("Sources/WorkLogApp/CaptureTokenPicker.swift")
        let search = try source("Sources/WorkLogApp/SearchScreen.swift")

        XCTAssertTrue(capture.contains(".frame(minWidth: 300, idealWidth: 400, maxWidth: 480)"))
        XCTAssertTrue(capture.contains(".frame(minWidth: 320, idealWidth: 420, maxWidth: 560)"))
        XCTAssertTrue(tokenPicker.contains(".frame(minWidth: 300, idealWidth: 340, maxWidth: 460)"))
        XCTAssertTrue(search.contains(".frame(minWidth: 300, idealWidth: 360, maxWidth: 460)"))
        XCTAssertTrue(search.contains(".frame(minWidth: 420, idealWidth: 540, maxWidth: 680"))
        XCTAssertTrue(search.contains(".frame(minWidth: 420, idealWidth: 560, maxWidth: 760"))

        XCTAssertFalse(capture.contains("* 36"), "업무 목록 뷰포트가 한 줄 높이로 계산되어 두 줄 제목이 잘리면 안 된다")
        XCTAssertTrue(capture.contains("CGFloat(keys.count) * 52"))
        XCTAssertTrue(capture.contains("ViewThatFits(in: .horizontal) {\n                        HStack(spacing: 12) {\n                            workDate(draft: draft)"))
        XCTAssertTrue(capture.contains("ViewThatFits(in: .horizontal) {\n                HStack(spacing: 8) { recoveryButtons }"))
        XCTAssertTrue(search.contains("usesHorizontalFilterBar"))
        XCTAssertTrue(search.contains(".onGeometryChange(for: Bool.self) { $0.size.width >= 560 }"))
        XCTAssertTrue(search.contains("HStack(spacing: 12) { filterSummaryItems }"))
        XCTAssertTrue(search.contains("if hasFilterActions {"))
        XCTAssertTrue(search.contains("HStack(spacing: 12) { filterActionItems }"),
                      "560pt 미만에서는 요약과 미리보기·AI 질문 버튼이 두 줄로 나뉜다")
        XCTAssertTrue(secretScopeHasWrapping(), "Secret key 목록 제목·키는 줄바꿈을 허용한다")
    }

    private func secretScopeHasWrapping() -> Bool {
        (try? source("Sources/WorkLogApp/SearchSecretScope.swift"))?.contains(".fixedSize(horizontal: false, vertical: true)") == true
    }

    func testCaptureAndSearchKeepIMEHotkeysDraftAndDateRules() throws {
        let files = try captureSearchSources()
        let all = files.map(\.1).joined(separator: "\n")
        XCTAssertGreaterThanOrEqual(all.components(separatedBy: "hasMarkedText").count - 1, 12,
                                    "IME 조합 보호 가드가 유지되어야 한다")
        XCTAssertGreaterThanOrEqual(all.components(separatedBy: "forwardingIME").count - 1, 3)

        let capture = try source("Sources/WorkLogApp/CapturePanel.swift")
        for token in ["handleTabShortcut", "performKeyEquivalent", "onOrdinarySave",
                      "onEscape", "onCycleTab", "onSelectTab", "onDate", "onStatus", "onBackToActions"] {
            XCTAssertTrue(capture.contains(token), "빠른 입력 단축키 처리 \(token)가 유지되어야 한다")
        }
        XCTAssertTrue(capture.contains("continueRecoveredDraft()"))
        XCTAssertTrue(capture.contains("markSessionCompleted()"))
        XCTAssertTrue(capture.contains("session.recoveredKinds.contains(session.tab)"))
        let blockIndex = try XCTUnwrap(capture.range(of: "if session.recoveredKinds.contains(session.tab)")?.lowerBound)
        let submitIndex = try XCTUnwrap(capture.range(of: "session.submitOrdinary()")?.lowerBound)
        XCTAssertLessThan(blockIndex, submitIndex, "복구한 초안은 이어 쓰기 확인 전에는 제출하지 않는다")
        XCTAssertTrue(capture.contains("dateBeforeEditing"))
        XCTAssertTrue(capture.contains("WorkDatePicker(title: \"달력\""))
        XCTAssertTrue(capture.contains("calendar: calendar)"))

        let search = try source("Sources/WorkLogApp/SearchScreen.swift")
        XCTAssertTrue(search.contains("WorkDatePicker(title: \"시작일\""))
        XCTAssertTrue(search.contains("calendar: environment.calendar)"))
        let picker = try source("Sources/WorkLogApp/AppRootView.swift")
        XCTAssertTrue(picker.contains(".environment(\\.calendar, calendar.calendar)"))
        XCTAssertTrue(picker.contains(".environment(\\.timeZone, calendar.timeZone)"))
        XCTAssertTrue(picker.contains("Locale(identifier: \"ko_KR\")"))
    }

    func testSearchSecretIsolationAndKoreanDatesRemainIntact() throws {
        let search = try source("Sources/WorkLogApp/SearchScreen.swift")
        let secretScope = try source("Sources/WorkLogApp/SearchSecretScope.swift")
        let capture = try source("Sources/WorkLogApp/CapturePanel.swift")

        XCTAssertTrue(search.contains("surface.scope == .secret ? secretQuery : surface.recordQuery"))
        XCTAssertTrue(search.contains("if surface.scope != .secret {\n            if model.text != query { model.text = query }"))
        XCTAssertTrue(search.contains("environment.vaultSession.searchTitles(query)"))
        XCTAssertTrue(search.contains("secretQuery = \"\"; completedQuery = \"\""))
        XCTAssertFalse(search.contains("item.value"))
        XCTAssertFalse(secretScope.contains("row.value"))
        XCTAssertTrue(secretScope.contains("MaskedValueText()"))
        XCTAssertTrue(secretScope.contains("가려진 값"))

        XCTAssertTrue(search.contains("KoreanDateLabel.monthDayWeekday(date, calendar: environment.calendar, includeYear: true)"))
        XCTAssertTrue(search.contains("workDate.map { KoreanDateLabel.monthDayWeekday($0, calendar: calendar, includeYear: true) } ?? \"날짜 없음\""))
        XCTAssertTrue(capture.contains("KoreanDateLabel.monthDayWeekday(draft.workDate, calendar: calendar)"))
        XCTAssertFalse(search.contains("workDate?.iso"))
        XCTAssertFalse(capture.contains("Text(warning).foregroundStyle(.orange)"))
    }

    func testRecoveredDraftSaveGuidanceAndMissingReferenceActions() throws {
        let capture = try source("Sources/WorkLogApp/CapturePanel.swift")
        XCTAssertTrue(capture.contains("var recoveryBlocked = false"))
        XCTAssertTrue(capture.contains("saveState.recoveryBlocked = true"))
        XCTAssertTrue(capture.contains("saveState.recoveryBlocked = false"))
        XCTAssertTrue(capture.contains("복구한 초안은 ‘이어 쓰기’를 선택한 뒤 저장할 수 있습니다."))
        XCTAssertTrue(capture.contains("Button(\"이어 쓰기\", action: continueRecoveredDraft)"))
        XCTAssertTrue(capture.contains("Button(\"폐기…\", action: requestNewDraft)"))
        XCTAssertTrue(capture.contains("Button(\"업무 선택 해제\", action: clear)"))
        XCTAssertTrue(capture.contains("Button(\"사용할 수 없는 프로젝트·태그 선택 해제\", action: clear)"))
        XCTAssertTrue(capture.contains("if session.recoveredKinds.contains(session.tab) {\n            saveState.recoveryBlocked = true"),
                      "저장 시 복구 초안이면 실패 재시도 대신 이어 쓰기 안내를 보여준다")
        XCTAssertEqual(capture.components(separatedBy: ".worklogHelp(\"\\(title) · 선택하고 바로 내용 입력\"").count - 1, 1,
                       "업무 행은 제목과 선택 안내를 하나의 툴팁으로 결합한다")
        XCTAssertFalse(capture.contains(".help(title)"),
                       "업무 행에 .help와 .worklogHelp를 겹쳐 제목 툴팁이 가려지면 안 된다")
    }

    /// 검색 결과에서 Secret 제목 → key 목록 단계의 데이터 흐름.
    private var temporaryRoots: [URL] = []
    override func tearDown() {
        for root in temporaryRoots { try? FileManager.default.removeItem(at: root) }
        temporaryRoots = []
        super.tearDown()
    }

    private func makeEnvironment() throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureSearchPolish-\(UUID().uuidString)")
        temporaryRoots.append(root)
        var settings = AppSettings(); settings.aiEnabled = false
        let paths = AppPaths(dataRoot: root.appendingPathComponent("data", isDirectory: true),
                             backupRoot: root.appendingPathComponent("backups", isDirectory: true))
        try SettingsStore(fileURL: paths.settingsFile).save(settings)
        return try AppEnvironment.open(AppEnvironmentOptions(
            paths: paths, keyStore: InMemoryVaultKeyStore(), authenticator: MockDeviceAuthenticator(),
            pasteboard: InMemoryPasteboard(), aiProvider: nil,
            clock: FixedClock(Date(timeIntervalSince1970: 1_700_000_000)), ids: SequentialIDGenerator()))
    }

    @MainActor func testSecretKeyListOnlyOpensAfterUnlockAndClearsOnLock() async throws {
        let env = try makeEnvironment()
        let canary = "FAKE_SEARCH_POLISH_CANARY_VALUE"
        try await env.vaultSession.unlock(reason: "가짜 검증 데이터 준비")
        let meta = try env.vaultSession.create(
            title: "가짜 개발 환경 설정 — 아주 긴 이름을 가진 자격증명 항목",
            groupName: "UI 검증 전용",
            rows: [SecretRowInput(key: "DEMO_SETTING_WITH_A_VERY_LONG_KEY_NAME", value: canary)])
        env.vaultSession.lock(.manual)
        let model = SecretsModel(environment: env)

        // 잠금 중에도 제목·그룹명 검색은 가능하지만 key 목록은 열리지 않는다.
        XCTAssertEqual(try env.vaultSession.searchTitles("가짜 개발").map(\.id), [meta.id])
        XCTAssertEqual(try env.vaultSession.searchTitles("UI 검증").map(\.id), [meta.id])
        model.open(meta)
        XCTAssertTrue(model.isLocked)
        XCTAssertTrue(model.rows.isEmpty)

        // 잠금 해제 후 key 목록은 행 ID와 key만 노출하고 값은 가림 상태다.
        await model.unlock()
        model.open(meta)
        XCTAssertEqual(model.rows.map(\.key), ["DEMO_SETTING_WITH_A_VERY_LONG_KEY_NAME"])
        XCTAssertFalse(model.showsValues, "검색 key 목록은 값을 평문으로 보여주지 않는다")
        XCTAssertEqual(model.selectedId, meta.id)

        // 일반 검색 인덱스에는 Secret 값이 들어가지 않는다.
        XCTAssertTrue(try env.search.search(SearchQuery(text: canary)).isEmpty)

        // 잠그면 key 목록도 즉시 비워진다.
        model.lock()
        XCTAssertTrue(model.rows.isEmpty)
        XCTAssertNil(model.selectedId)
        XCTAssertTrue(model.isLocked)
    }

    func testCaptureAndSearchAccessibilityLabelsAndTooltipsArePresent() throws {
        let capture = try source("Sources/WorkLogApp/CapturePanel.swift")
        let search = try source("Sources/WorkLogApp/SearchScreen.swift")
        let panel = try source("Sources/WorkLogApp/SearchPanel.swift")
        let secretCapture = try source("Sources/WorkLogApp/SecretCaptureView.swift")
        let tokenPicker = try source("Sources/WorkLogApp/CaptureTokenPicker.swift")
        let secretScope = try source("Sources/WorkLogApp/SearchSecretScope.swift")

        XCTAssertTrue(capture.contains(".accessibilityLabel(\"빠른 입력 닫기\")"))
        XCTAssertTrue(capture.contains("private var keyboardHints: some View"))
        XCTAssertTrue(capture.contains("accessibilityValue(model.relatedRecords.isEmpty ? \"연결 없음\""))
        XCTAssertTrue(capture.contains(".accessibilityLabel(\"삭제된 업무 선택 해제\")"))
        XCTAssertTrue(search.contains("private var keyboardHintsVoiceOver: String"))
        XCTAssertTrue(search.contains(".accessibilityLabel(Text(keyboardHintsVoiceOver))"))
        XCTAssertTrue(search.contains(".accessibilityLabel(\"검색어 지우기\")"))
        XCTAssertTrue(search.contains(".accessibilityAddTraits(.isHeader)"))
        XCTAssertTrue(panel.contains(".accessibilityLabel(\"검색 패널 닫기\")"))
        XCTAssertTrue(secretCapture.contains("accessibilityLabel(\"Secret 잠금 해제 중\")"))
        XCTAssertTrue(secretCapture.contains("accessibilityLabel(\"Control Tab 다음 유형"))
        XCTAssertTrue(tokenPicker.contains(".accessibilityLabel(\"위아래로 이동, Return 선택, Escape로 닫기\")"))
        XCTAssertTrue(secretScope.contains(".accessibilityLabel(\"위아래로 선택, Return 값 복사"))
    }
}
