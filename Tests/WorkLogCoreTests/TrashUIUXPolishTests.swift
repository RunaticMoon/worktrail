import XCTest
@testable import WorkLogCore

/// Cycle 10 Secret 휴지통(TrashScreen·SecretTrashList) UI·접근성·격리 정리 회귀 검사.
///
/// App 타깃은 이 테스트 타깃에서 직접 import할 수 없으므로, 기존 저장소의
/// 소스 구조 검사 방식(SecretsUIUXPolishTests, SettingsUIUXPolishTests)과 동일하게
/// 앱 소스를 읽어 최소 불변식을 확인한다. 실제 렌더링·VoiceOver 발화·실제 대비·
/// 200% 확대·키보드 포커스 이동은 별도 macOS 화면 검증으로 구분한다.
final class TrashUIUXPolishTests: XCTestCase {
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

    private func secretTrashBlock() throws -> String {
        let screen = try source("Sources/WorkLogApp/SecretsScreen.swift")
        let start = try XCTUnwrap(screen.range(of: "@MainActor struct SecretTrashList: View"),
                                  "SecretTrashList 선언을 찾지 못했습니다")
        return String(screen[start.lowerBound...])
    }

    func testSecretTrashScreensUseThemeContrastAndConsistentKoreanCopy() throws {
        let trashScreen = try source("Sources/WorkLogApp/TrashScreen.swift")
        let secretsScreen = try source("Sources/WorkLogApp/SecretsScreen.swift")
        let trashList = try secretTrashBlock()

        for (name, text) in [("TrashScreen.swift", trashScreen), ("SecretTrashList", trashList)] {
            for raw in [".foregroundStyle(.secondary)", ".foregroundStyle(.orange)",
                        ".foregroundStyle(.red)", ".foregroundStyle(.green)"] {
                XCTAssertFalse(text.contains(raw),
                               "\(name)에 대비 높이기·테마를 무시하는 \(raw)가 남아 있음")
            }
        }

        XCTAssertTrue(trashScreen.contains("ScreenHeader(title: \"휴지통\", purpose: \"Secret 전용 · 복원·영구 삭제\")"))
        XCTAssertTrue(trashScreen.contains("Secret 전용 휴지통입니다. 일반 기록은 삭제 기능이 없어 휴지통 대상이 아닙니다. Secret은 기기 안의 암호화 보관함에만 저장되며 AI 요청·일반 검색·진단 로그·일반 기록 저장소에는 포함되지 않습니다."),
                      "휴지통이 Secret 전용이며 일반 기록·AI·검색·로그와 분리된다는 안내를 유지한다")
        XCTAssertTrue(secretsScreen.contains("ScreenHeader(title: \"Secret 휴지통\", purpose: \"Secret 전용 · 항목과 이전 버전 복원\")"),
                      "시트와 사이드바 휴지통 화면의 목적 문구를 같은 용어로 맞춘다")

        XCTAssertTrue(trashList.contains("@Environment(\\.colorSchemeContrast) private var contrast"))
        XCTAssertTrue(trashList.contains("private var mutedText: Color"))
        XCTAssertTrue(trashList.contains("contrast == .increased ? WorkLogTheme.text : WorkLogTheme.muted"))
        XCTAssertTrue(trashList.contains(".foregroundStyle(mutedText)"),
                      "그룹명·동작 안내는 대비 높이기에서 기본 라벨 색을 쓴다")
        XCTAssertFalse(trashList.contains("foregroundStyle(WorkLogTheme.muted)"),
                       "휴지통 목록은 공용 muted 색을 직접 쓰지 않는다")

        XCTAssertTrue(trashList.contains("StateView(kind: .empty, title: \"휴지통이 비어 있습니다\","))
        XCTAssertTrue(trashList.contains("Secret 화면에서 항목을 연 뒤 ‘휴지통으로 이동…’을 선택하세요. 복원하면 항목과 이전 버전이 함께 돌아옵니다."),
                      "빈 상태에서 항목을 휴지통으로 옮기는 경로와 복원 결과를 안내한다")
        XCTAssertTrue(trashList.contains("복원하면 항목과 이전 버전이 함께 Secret 보관함으로 돌아옵니다. 영구 삭제는 현재 보관함에서 지우며 과거 백업에는 남을 수 있습니다."),
                      "목록이 있을 때도 복원과 영구 삭제의 차이를 현재 보관함·과거 백업 기준으로 안내한다")
        XCTAssertTrue(trashList.contains("기기 인증 후 Secret 항목과 이전 버전을 복원하거나 현재 보관함에서 영구 삭제할 수 있습니다."),
                      "잠금 상태에서 가능한 동작과 인증 필요성을 안내한다")
        XCTAssertTrue(trashList.contains("초안은 암호화해 보존했습니다. Secret 화면에서 초안을 복구하거나 버린 뒤 다시 시도하세요."),
                      "초안 상태에서는 기존 ‘초안 복구/버리기’ 용어를 유지한다")
        XCTAssertTrue(trashList.contains("Text(\"‘\\(purgeTitle)’의 현재 항목과 모든 버전을 삭제합니다. 과거 백업에는 남을 수 있습니다.\")"),
                      "영구 삭제 확인창에서 대상 항목과 과거 백업 한계를 구체적으로 알린다")
        XCTAssertTrue(trashList.contains("private var purgeTitle: String"))
        XCTAssertTrue(trashList.contains("return \"선택한 Secret\""),
                      "제목이 비어 있어도 확인창 문구가 끊기지 않는다")

        XCTAssertTrue(trashList.contains("ViewThatFits(in: .horizontal)"))
        XCTAssertTrue(trashList.contains(".frame(maxWidth: .infinity, alignment: .leading)"))
        XCTAssertTrue(trashList.contains(".fixedSize(horizontal: false, vertical: true)"))
        XCTAssertTrue(trashList.contains(".multilineTextAlignment(.leading)"))
        XCTAssertTrue(trashList.contains("if let group = item.groupName, !group.isEmpty"),
                      "빈 그룹 이름은 빈 줄을 만들지 않는다")
    }

    func testSecretTrashScreensExposeAccessibilityLabelsHintsAndKeyboardFlow() throws {
        let trashScreen = try source("Sources/WorkLogApp/TrashScreen.swift")
        let trashList = try secretTrashBlock()

        XCTAssertTrue(trashList.contains(".accessibilityLabel(Text(model.isLocked ? \"Secret 휴지통 잠김\" : \"Secret 휴지통 잠금 해제됨\"))"))
        XCTAssertTrue(trashList.contains(".accessibilityLabel(\"Secret 휴지통 잠금 해제\")"))
        XCTAssertTrue(trashList.contains(".accessibilityHint(\"기기 인증 후 휴지통 항목과 이전 버전을 복원하거나 영구 삭제할 수 있습니다\")"))
        XCTAssertTrue(trashList.contains(".accessibilityAddTraits(.isHeader)"),
                      "휴지통 항목 제목을 VoiceOver 제목 탐색으로 찾을 수 있다")
        XCTAssertTrue(trashList.contains(".accessibilityLabel(Text(\"\\(item.title) 복원\"))"))
        XCTAssertTrue(trashList.contains(".accessibilityHint(\"확인 없이 항목과 이전 버전을 Secret 보관함으로 되돌립니다\")"),
                      "복원은 별도 확인 없이 즉시 실행된다는 점을 VoiceOver로 알린다")
        XCTAssertTrue(trashList.contains(".accessibilityLabel(Text(\"\\(item.title) 영구 삭제\"))"))
        XCTAssertTrue(trashList.contains(".accessibilityHint(\"확인 후 현재 보관함의 항목과 모든 버전을 삭제합니다. 과거 백업에는 남을 수 있습니다\")"),
                      "영구 삭제는 확인창과 과거 백업 한계를 VoiceOver로 알린다")
        XCTAssertTrue(trashList.contains(".worklogHelp(\"Secret 휴지통 잠금 해제\")"))
        XCTAssertTrue(trashList.contains(".worklogHelp(\"항목과 이전 버전 복원\")"))
        XCTAssertTrue(trashList.contains(".worklogHelp(\"현재 보관함에서 영구 삭제\")"))
        XCTAssertTrue(trashList.contains(".focusable().focused($focusedAction, equals: \"unlock\")"))
        XCTAssertTrue(trashList.contains(".focused($focusedAction, equals: item.id)"))
        XCTAssertGreaterThanOrEqual(trashList.components(separatedBy: ".worklogKeyboardActivation").count - 1, 3,
                                    "잠금 해제·복원·영구 삭제 버튼이 Return/Space로 동작한다")
        XCTAssertTrue(trashScreen.contains(".onChange(of: needsContentFocus)"),
                      "목록이 비거나 잠금 상태가 바뀌면 빈 상태 또는 첫 동작으로 포커스를 옮긴다")

        // 접근성 라벨·툴팁은 제목·그룹 같은 메타데이터만 쓰고 Secret 값을 노출하지 않는다.
        for (name, text) in [("TrashScreen.swift", trashScreen), ("SecretTrashList", trashList)] {
            let lines = text.components(separatedBy: .newlines)
            for (index, line) in lines.enumerated() {
                guard ["accessibilityLabel", "accessibilityHint", "accessibilityValue",
                       "accessibilityHelp", "worklogHelp", ".help("].contains(where: { line.contains($0) }) else { continue }
                XCTAssertFalse(line.contains("row.value") || line.contains("model.rows"),
                               "\(name):\(index + 1) 접근성 라벨·툴팁에 Secret 값이 들어가면 안 된다")
            }
        }
    }

    func testSecretTrashFlowKeepsVaultOnlyIsolation() throws {
        let trashScreen = try source("Sources/WorkLogApp/TrashScreen.swift")
        let trashList = try secretTrashBlock()
        let model = try source("Sources/WorkLogCore/Presentation/SecretsModel.swift")
        let all = [trashScreen, trashList, model].joined(separator: "\n")
        for token in ["URLSession", "NSURLConnection", "NWConnection", "AIProvider",
                      "aiProvider", "SecItem", "SecKeychain", "kSecClass",
                      "generateSubmission", "generatePerformance", "print(", "NSLog", "os_log", "Logger"] {
            XCTAssertFalse(all.contains(token), "Secret 휴지통 화면·모델에 \(token) 호출이 들어가면 안 된다")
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
            .appendingPathComponent("TrashUIUXPolish-\(UUID().uuidString)")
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

    @MainActor func testFakeTrashFlowRestoresHistoryPurgesCurrentCopyAndNeverLeaksValues() async throws {
        let env = try makeEnvironment()
        let canaryKey = "FAKE_TRASH_KEY_CANARY"
        let canaryValue = "FAKE_TRASH_VALUE_CANARY"
        let canarySecondValue = "FAKE_TRASH_VALUE_CANARY_TWO"
        let title = "가짜 휴지통 검증용 아주 긴 Secret 제목 — 좁은 폭과 긴 이름 확인"
        let group = "가짜 휴지통 검증 그룹 — 아주 긴 그룹 이름"

        try await env.vaultSession.unlock(reason: "가짜 휴지통 검증 데이터 준비")
        let meta = try env.vaultSession.create(
            title: title, groupName: group,
            rows: [SecretRowInput(key: canaryKey, value: canaryValue)])
        let firstRow = try XCTUnwrap(try env.vaultSession.currentRows(secretId: meta.id).first)
        _ = try env.vaultSession.save(secretId: meta.id, changes: SecretChangeSet(upserts: [
            SecretRowInput(id: firstRow.id, key: canaryKey, value: canarySecondValue)
        ]))
        let revisionCount = try env.vaultSession.revisions(secretId: meta.id).count
        XCTAssertGreaterThanOrEqual(revisionCount, 2)

        let model = SecretsModel(environment: env)
        XCTAssertTrue(model.acquireEditor(.main))
        try env.vaultSession.moveToTrash(secretId: meta.id)
        model.searchTitles(); model.loadTrash()

        XCTAssertTrue(model.titles.isEmpty, "휴지통 항목은 일반 제목 목록에서 숨긴다")
        XCTAssertEqual(model.trashItems.map(\.id), [meta.id])
        XCTAssertEqual(model.trashItems.first?.title, title)
        XCTAssertEqual(model.trashItems.first?.groupName, group)
        XCTAssertNotNil(model.trashItems.first?.deletedAt)
        XCTAssertNil(model.message?.range(of: canaryKey))
        XCTAssertNil(model.message?.range(of: canaryValue))
        XCTAssertTrue(try env.search.search(SearchQuery(text: canaryValue)).isEmpty)
        XCTAssertTrue(try env.search.search(SearchQuery(text: canaryKey)).isEmpty)
        XCTAssertTrue(try env.search.search(SearchQuery(text: canarySecondValue)).isEmpty)

        for file in [env.options.paths.workDatabase,
                     URL(fileURLWithPath: env.options.paths.workDatabase.path + "-wal"),
                     env.options.paths.vaultDatabase,
                     URL(fileURLWithPath: env.options.paths.vaultDatabase.path + "-wal")] {
            for canary in [canaryKey, canaryValue, canarySecondValue] {
                XCTAssertFalse(fileContains(canary, at: file), "\(file.lastPathComponent)에 Secret 평문이 들어감")
            }
        }

        // 잠그면 휴지통 메타데이터도 메모리에서 내리고, 다시 풀면 같은 항목과 이력이 돌아온다.
        model.lock()
        XCTAssertTrue(model.isLocked)
        XCTAssertTrue(model.trashItems.isEmpty)
        XCTAssertNil(model.message?.range(of: canaryValue))
        await model.unlock()
        XCTAssertFalse(model.isLocked)
        XCTAssertEqual(model.trashItems.map(\.id), [meta.id])

        XCTAssertTrue(model.acquireEditor(.main))
        model.restoreTrash(meta.id)
        XCTAssertTrue(model.trashItems.isEmpty)
        XCTAssertEqual(model.titles.map(\.id), [meta.id])
        model.open(try XCTUnwrap(model.titles.first))
        XCTAssertEqual(model.revisions.count, revisionCount, "복원하면 같은 항목과 이전 버전 이력이 함께 돌아온다")
        XCTAssertFalse(model.showsValues)
        XCTAssertFalse(model.message?.contains(canaryValue) == true)

        // 다시 휴지통에 넣고 영구 삭제하면 현재 보관함에서만 사라지고 과거 백업 한계를 안내한다.
        model.moveToTrash()
        XCTAssertEqual(model.trashItems.map(\.id), [meta.id])
        model.purge(meta.id)
        XCTAssertTrue(model.trashItems.isEmpty)
        XCTAssertTrue(model.titles.isEmpty)
        XCTAssertEqual(model.trashItems.count, 0)
        XCTAssertTrue(model.message?.contains("과거 백업에는 남을 수 있습니다.") == true)
        XCTAssertFalse(model.message?.contains(canaryValue) == true)
        XCTAssertFalse(model.message?.contains(canaryKey) == true)
        XCTAssertTrue(try env.search.search(SearchQuery(text: canarySecondValue)).isEmpty)
    }
}
