import XCTest
@testable import WorkLogCore

/// Cycle 9 Secret 화면(목록·조회·편집) UI 정리 회귀 검사.
///
/// App 타깃은 이 테스트 타깃에서 직접 import할 수 없으므로, 기존 저장소의
/// 소스 구조 검사 방식(CaptureSearchUIUXPolishTests, MeetingUIUXPolishTests)과 동일하게
/// 앱 소스를 읽어 최소 불변식을 확인한다. 렌더링·VoiceOver 발화·실제 대비는
/// 별도 macOS 화면 검증으로 구분한다.
final class SecretsUIUXPolishTests: XCTestCase {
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

    private func secretUISources() throws -> [(String, String)] {
        try [
            ("SecretsScreen.swift", source("Sources/WorkLogApp/SecretsScreen.swift")),
            ("SecretEditorView.swift", source("Sources/WorkLogApp/SecretEditorView.swift")),
            ("SecretViewerTable.swift", source("Sources/WorkLogApp/SecretViewerTable.swift")),
            ("SecretCaptureView.swift", source("Sources/WorkLogApp/SecretCaptureView.swift")),
        ]
    }

    func testSecretScreensUseThemeAndHonorIncreasedContrast() throws {
        for (name, text) in try secretUISources() {
            for raw in [".foregroundStyle(.secondary)", ".foregroundStyle(.orange)",
                        ".foregroundStyle(.red)", ".foregroundStyle(.green)"] {
                XCTAssertFalse(text.contains(raw), "\(name)에 대비 높이기·테마를 무시하는 \(raw)가 남아 있음")
            }
        }
        let screen = try source("Sources/WorkLogApp/SecretsScreen.swift")
        let editor = try source("Sources/WorkLogApp/SecretEditorView.swift")
        let viewer = try source("Sources/WorkLogApp/SecretViewerTable.swift")

        XCTAssertTrue(screen.contains("@Environment(\\.colorSchemeContrast) private var contrast"))
        XCTAssertTrue(screen.contains("contrast == .increased ? WorkLogTheme.text : WorkLogTheme.muted"))
        XCTAssertTrue(screen.contains("StatusBadge(label: model.isLocked ? \"잠김\" : \"잠금 해제됨\""),
                      "목록·휴지통·빠른 입력의 잠금 상태 표기를 통일한다")
        XCTAssertTrue(editor.contains("@Environment(\\.colorSchemeContrast) private var contrast"))
        XCTAssertTrue(editor.contains("struct SecretEditorWarningLabel"))
        XCTAssertTrue(editor.contains("contrast == .increased ? WorkLogTheme.text : tone.color"))
        XCTAssertTrue(editor.contains("SecretEditorWarningLabel(message: \"중복 key"))
        XCTAssertTrue(editor.contains("SecretEditorWarningLabel(message: \"가림 문자만"))
        XCTAssertTrue(editor.contains("SecretEditorWarningLabel(message: \"구분이 모호해"))
        XCTAssertTrue(viewer.contains("contrast == .increased ? WorkLogTheme.text : WorkLogTheme.accent"))
        XCTAssertTrue(viewer.contains("contrast == .increased ? 3 : 2"))
    }

    func testSecretScreensUseFlexibleLayoutsKoreanDatesAndWrapping() throws {
        let screen = try source("Sources/WorkLogApp/SecretsScreen.swift")
        let editor = try source("Sources/WorkLogApp/SecretEditorView.swift")

        XCTAssertTrue(screen.contains("purpose: \"기기 인증으로 여는 로컬 Secret 보관함\""))
        XCTAssertTrue(screen.contains("geometry.size.width < 640"))
        XCTAssertTrue(screen.contains("usesTitlePopover = width < 640"),
                      "960pt 창의 콘텐츠 폭에서는 목록·상세를 나란히 두고, 진짜 좁은 폭에서만 popover를 쓴다")
        XCTAssertFalse(screen.contains(".frame(width: 320, height: 380)"),
                       "보관함 목록 popover는 좁은 폭과 큰 글자에서 잘리지 않아야 한다")
        XCTAssertTrue(screen.contains(".frame(minWidth: 300, idealWidth: 340, maxWidth: 420,"))
        XCTAssertTrue(screen.contains("minHeight: 320, idealHeight: 380, maxHeight: 460"))
        XCTAssertTrue(screen.contains("minWidth: 360, idealWidth: 540, maxWidth: 680"))

        XCTAssertTrue(screen.contains("private func revisionDateLabel"))
        XCTAssertTrue(screen.contains("locale: Locale(identifier: \"ko_KR\")"))
        XCTAssertTrue(screen.contains("calendar: calendar.calendar"))
        XCTAssertTrue(screen.contains("timeZone: calendar.timeZone"))
        XCTAssertFalse(screen.contains("formatted(Date.FormatStyle(date: .numeric, time: .shortened, timeZone: calendar.timeZone))"),
                       "이전 버전 날짜가 시스템 로케일·캘린더에 따라 달라지면 안 된다")
        XCTAssertTrue(screen.contains(".multilineTextAlignment(.leading)"))
        XCTAssertTrue(screen.contains(".fixedSize(horizontal: false, vertical: true)"))

        XCTAssertTrue(editor.contains("private var editorHeaderLabel"))
        XCTAssertTrue(editor.contains("private var editorVisibilityButton"))
        XCTAssertTrue(editor.contains("private var pastePreviewActions"))
        XCTAssertTrue(editor.contains("private var pasteAppendActions"))
        let fitsCount = editor.components(separatedBy: "ViewThatFits(in: .horizontal)").count - 1
        XCTAssertGreaterThanOrEqual(fitsCount, 4,
                                    "편집 헤더·붙여넣기 버튼·하단 작업 행이 좁은 폭에서 두 줄로 나뉜다")
        XCTAssertFalse(editor.contains(".foregroundStyle(.secondary)"))
        XCTAssertTrue(editor.contains(".foregroundStyle(WorkLogTheme.muted)"))
    }

    func testSecretScreensExposeAccessibilityLabelsHintsAndTooltips() throws {
        let screen = try source("Sources/WorkLogApp/SecretsScreen.swift")
        let editor = try source("Sources/WorkLogApp/SecretEditorView.swift")
        let viewer = try source("Sources/WorkLogApp/SecretViewerTable.swift")

        XCTAssertTrue(screen.contains(".accessibilityLabel(\"Secret 제목 검색\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(Text(\"\\(group.label), \\(group.items.count)개\"))"))
        XCTAssertTrue(screen.contains(".accessibilityHint(model.isLocked ? \"선택하면 잠금 해제 안내를 표시합니다\" : \"선택하면 항목을 엽니다\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"Command Option F 제목 찾기, 아래 화살표 목록, Return 열기, Command E 편집, Command L 목록 복귀\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(Text(model.isLocked ? \"Secret 보관함 잠김\" : \"Secret 보관함 잠금 해제됨\"))"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"기기 인증으로 Secret 잠금 해제\")"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"Secret 보관함 목록 열기\")"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"이전 버전 내용 미리보기\")"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"저장할 때마다 남는 이전 버전 목록\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(Text(\"버전 \\(revision.version), \\(date)\"))"))
        XCTAssertTrue(screen.contains(".accessibilityAddTraits(.isHeader)"))

        XCTAssertTrue(editor.contains("private var keyboardHintVoiceOver"))
        XCTAssertTrue(editor.contains(".accessibilityLabel(Text(keyboardHintVoiceOver))"))
        XCTAssertTrue(editor.contains(".accessibilityHint(\"비우면 임시 제목으로 저장합니다\")"))
        XCTAssertTrue(editor.contains(".accessibilityLabel(\"가려진 값\")"))
        XCTAssertTrue(editor.contains(".accessibilityHint(\"행 \\(rowNumber(rowID)) 값 편집\")"))
        XCTAssertTrue(editor.contains(".accessibilityHint(\"미리보기 행 \\(index + 1) 값 편집\")"))
        XCTAssertTrue(editor.contains(".accessibilityHint(pasteExpanded ? \"붙여넣기 입력 접기\" : \"붙여넣기 입력 펼치기\")"))
        XCTAssertTrue(editor.contains(".worklogKeyboardActivation(onMoveToTrash)"))
        XCTAssertTrue(editor.contains(".worklogHelp(\"클립보드의 텍스트를 key·값 행으로 분리해 미리보기\")"))
        XCTAssertTrue(editor.contains(".worklogHelp(\"입력한 텍스트를 key·값 행으로 분리해 미리보기\")"))
        XCTAssertTrue(editor.contains(".worklogHelp(\"미리보기 행을 표에 추가\")"))
        XCTAssertTrue(editor.contains(".worklogHelp(\"붙여넣기 미리보기 취소\")"))

        XCTAssertTrue(viewer.contains(".accessibilityLabel(\"클릭, Return, Command C로 복사. 위아래 화살표로 선택 이동.\")"))
        XCTAssertTrue(viewer.contains(".accessibilityHint(model.showsValues ? \"값을 가립니다\" : \"값을 표시합니다\")"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"항목과 이전 버전을 휴지통으로 이동\")"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"항목과 이전 버전 복원\")"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"현재 보관함에서 영구 삭제\")"))
    }

    func testSecretTooltipsAndLabelsNeverExposeValues() throws {
        for (name, text) in try secretUISources() {
            let lines = text.components(separatedBy: .newlines)
            for (index, line) in lines.enumerated() {
                guard ["accessibilityLabel", "accessibilityHint", "accessibilityValue",
                       "worklogHelp", ".help("].contains(where: { line.contains($0) }) else { continue }
                XCTAssertFalse(line.contains("\\(row.value)") || line.contains("\\(model.rows"),
                               "\(name):\(index + 1) 접근성 라벨·툴팁에 값이 들어가면 안 된다")
                XCTAssertFalse(line.contains("worklogHelp(row.value)") || line.contains(".help(row.value)"),
                               "\(name):\(index + 1) 툴팁에 값이 들어가면 안 된다")
            }
        }
        let viewer = try source("Sources/WorkLogApp/SecretViewerTable.swift")
        XCTAssertTrue(viewer.contains("else { MaskedValueText() }"))
        XCTAssertTrue(viewer.contains(".accessibilityLabel(Text(\"\\(row.key), \\(model.showsValues && canRead ? \"값 표시됨\" : \"값 가려짐\"), Return으로 복사\"))"))
        let screen = try source("Sources/WorkLogApp/SecretsScreen.swift")
        XCTAssertTrue(screen.contains("if model.showsValues && canUseEditor {"))
        XCTAssertTrue(screen.contains("else { MaskedValueText() }"))
    }

    func testSecretScreensKeepLocalOnlyNoNetworkOrAIOrKeychainCalls() throws {
        let sources = try secretUISources()
        let all = try sources.map(\.1).joined(separator: "\n")
            + "\n" + source("Sources/WorkLogCore/Presentation/SecretsModel.swift")
        for token in ["URLSession", "NSURLConnection", "NWConnection", "AIProvider",
                      "aiProvider", "SecItem", "SecKeychain", "kSecClass",
                      "generateSubmission", "generatePerformance", "print(", "NSLog", "os_log"] {
            XCTAssertFalse(all.contains(token), "Secret 화면·모델에 \(token) 호출이 들어가면 안 된다")
        }
        for (name, text) in sources {
            XCTAssertFalse(text.contains("URLSession"), "\(name)은 로컬 전용이어야 한다")
        }
    }

    private var temporaryRoots: [URL] = []
    override func tearDown() {
        for root in temporaryRoots { try? FileManager.default.removeItem(at: root) }
        temporaryRoots = []
        super.tearDown()
    }

    private func makeEnvironment() throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SecretsUIUXPolish-\(UUID().uuidString)")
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

    private func fileContains(_ text: String, at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        return data.range(of: Data(text.utf8)) != nil
    }

    @MainActor func testFakeSecretValuesStayOutOfMetadataSearchWorkDatabaseAndMessages() async throws {
        let env = try makeEnvironment()
        let canaryKey = "FAKE_UI_POLISH_KEY_CANARY"
        let canaryValue = "FAKE_UI_POLISH_VALUE_CANARY"
        let title = "가짜 UI 검증용 아주 긴 Secret 제목 — 긴 이름과 좁은 폭 확인"
        let group = "가짜 UI 검증 그룹 — 아주 긴 그룹 이름"
        try await env.vaultSession.unlock(reason: "가짜 UI 검증 데이터 준비")
        let meta = try env.vaultSession.create(
            title: title, groupName: group,
            rows: [SecretRowInput(key: canaryKey, value: canaryValue)])
        env.vaultSession.lock(.manual)

        let model = SecretsModel(environment: env)
        XCTAssertTrue(model.isLocked)
        model.open(meta)
        XCTAssertTrue(model.rows.isEmpty, "잠금 중에는 값·key 행이 모델에도 남지 않는다")

        // 제목·그룹 메타데이터 검색만 잠금 중 허용되고 값은 검색 대상이 아니다.
        XCTAssertEqual(try env.vaultSession.searchTitles("긴 이름").map(\.id), [meta.id])
        XCTAssertEqual(model.titles.map(\.groupName), [group])

        await model.unlock()
        model.open(meta)
        XCTAssertFalse(model.showsValues, "잠금 해제 직후에도 값은 가려진 상태다")
        XCTAssertEqual(model.rows.map(\.key), [canaryKey])
        XCTAssertFalse(model.message?.contains(canaryValue) == true)
        XCTAssertFalse(model.message?.contains(canaryKey) == true)
        XCTAssertFalse(model.titles.contains { $0.title.contains(canaryValue) || ($0.groupName ?? "").contains(canaryValue) })

        model.copyRow(model.rows[0])
        XCTAssertFalse(model.message?.contains(canaryValue) == true,
                       "복사 안내 문구에 값이 섞이면 안 된다")

        // 일반 검색 인덱스와 work.sqlite에는 Secret key·값이 들어가지 않는다.
        XCTAssertTrue(try env.search.search(SearchQuery(text: canaryValue)).isEmpty)
        XCTAssertTrue(try env.search.search(SearchQuery(text: canaryKey)).isEmpty)
        let workFiles = [env.options.paths.workDatabase,
                         URL(fileURLWithPath: env.options.paths.workDatabase.path + "-wal")]
        for file in workFiles where FileManager.default.fileExists(atPath: file.path) {
            XCTAssertFalse(fileContains(canaryKey, at: file), "work.sqlite에 Secret key 평문이 들어감")
            XCTAssertFalse(fileContains(canaryValue, at: file), "work.sqlite에 Secret value 평문이 들어감")
        }
        // vault.sqlite 자체도 평문 key·값을 저장하지 않는다.
        let vaultFiles = [env.options.paths.vaultDatabase,
                          URL(fileURLWithPath: env.options.paths.vaultDatabase.path + "-wal")]
        for file in vaultFiles where FileManager.default.fileExists(atPath: file.path) {
            XCTAssertFalse(fileContains(canaryKey, at: file), "vault.sqlite에 Secret key 평문이 남음")
            XCTAssertFalse(fileContains(canaryValue, at: file), "vault.sqlite에 Secret value 평문이 남음")
        }

        model.lock()
        XCTAssertTrue(model.rows.isEmpty)
        XCTAssertTrue(model.revisionRows.isEmpty)
        XCTAssertFalse(model.showsValues)
        XCTAssertNil(model.selectedId)
        XCTAssertFalse(model.message?.contains(canaryValue) == true)
    }
}
