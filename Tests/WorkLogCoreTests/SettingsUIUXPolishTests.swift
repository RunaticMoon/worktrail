import XCTest
@testable import WorkLogCore

/// Cycle 10 설정 화면(SettingsScreen) UI·접근성 정리 회귀 검사.
///
/// App 타깃은 이 테스트 타깃에서 직접 import할 수 없으므로, 기존 저장소의
/// 소스 구조 검사 방식(DayUIUXPolishTests, SecretsUIUXPolishTests)과 동일하게
/// 앱 소스를 읽어 최소 불변식을 확인한다. 실제 렌더링·VoiceOver 발화·실제 대비·
/// 200% 확대·키보드 탐색은 별도 macOS 화면 검증으로 구분한다.
final class SettingsUIUXPolishTests: XCTestCase {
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

    func testSettingsScreenUsesThemeAndHonorsIncreasedContrast() throws {
        let screen = try source("Sources/WorkLogApp/SettingsScreen.swift")

        for raw in [".foregroundStyle(.secondary)", ".foregroundStyle(.orange)",
                    ".foregroundStyle(.red)", ".foregroundStyle(.green)"] {
            XCTAssertFalse(screen.contains(raw), "대비 높이기·테마를 무시하는 \(raw)가 남아 있음")
        }
        XCTAssertTrue(screen.contains("@Environment(\\.colorSchemeContrast) private var contrast"))
        XCTAssertTrue(screen.contains("private var mutedText: Color"))
        XCTAssertTrue(screen.contains("contrast == .increased ? WorkLogTheme.text : WorkLogTheme.muted"))
        XCTAssertTrue(screen.contains(".foregroundStyle(mutedText)"),
                      "보조 문구·키캡·미등록 표시는 대비 높이기에서 기본 라벨 색을 쓴다")
        XCTAssertTrue(screen.contains("contrast == .increased ? WorkLogTheme.text : StatusTone.warning.color"))
        XCTAssertTrue(screen.contains("if contrast == .increased {"))
        XCTAssertTrue(screen.contains("RoundedRectangle(cornerRadius: 10).stroke(WorkLogTheme.text, lineWidth: 1)"))
        XCTAssertFalse(screen.contains("foregroundStyle(WorkLogTheme.muted)"),
                       "공용 muted 색을 직접 쓰지 않고 대비 높이기를 반영하는 mutedText를 쓴다")
        XCTAssertTrue(screen.contains(".multilineTextAlignment(.leading)"))
    }

    func testSettingsFieldsWrapForCompactWidths() throws {
        let screen = try source("Sources/WorkLogApp/SettingsScreen.swift")

        XCTAssertTrue(screen.contains("private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View"))
        XCTAssertTrue(screen.contains("LabeledContent(title) {"))
        XCTAssertTrue(screen.contains("private func numberField(_ title: String, value: Binding<Int>, unit: String, range: String) -> some View"))
        XCTAssertTrue(screen.contains("private func numberInput("))
        XCTAssertTrue(screen.contains("accessibilityHint(\"\\(range) 범위의 숫자를 입력합니다\")"))
        XCTAssertGreaterThanOrEqual(screen.components(separatedBy: "ViewThatFits(in: .horizontal)").count - 1, 7,
                                    "설정 필드·숫자 필드·API 키 / 연결 상태 / 모델 목록 / 백업 / 푸터 동작 행이 좁은 폭에서 세로로 나뉜다")

        for title in ["AI 연결 방식", "Codex CLI 실행 파일", "API 기본 URL", "기본 모델", "API 키",
                      "모델 직접 지정", "추가 스킬", "백업 위치", "월요일 검토 알림"] {
            XCTAssertTrue(screen.contains("field(\"\(title)\")"),
                          "\(title) 입력은 좁은 폭에서 라벨과 내용이 세로로 분리되는 field 안에 둔다")
        }
        XCTAssertFalse(screen.contains(".frame(minWidth: 180"), "고정 최소 폭이 좁은 창에서 가로 넘침을 만든다")
        XCTAssertFalse(screen.contains(".frame(minWidth: 150"), "고정 최소 폭이 좁은 창에서 가로 넘침을 만든다")
        XCTAssertTrue(screen.contains("Text(jobTitle(type))\n                .fixedSize(horizontal: false, vertical: true)"),
                      "긴 작업 이름은 좁은 폭에서 줄바꿈한다")
        XCTAssertTrue(screen.contains(".fixedSize(horizontal: false, vertical: true)"))
        XCTAssertFalse(screen.contains(".lineLimit(1)"), "설정 도움말·상태 문구를 한 줄로 자르지 않는다")
        XCTAssertTrue(screen.contains("textSelection(.enabled)"), "백업 위치 경로는 선택해 복사할 수 있다")
    }

    func testSettingsScreenExposesAccessibilityLabelsHintsAndTooltips() throws {
        let screen = try source("Sources/WorkLogApp/SettingsScreen.swift")

        XCTAssertTrue(screen.contains("@Environment(\\.colorSchemeContrast) private var contrast"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"설정 항목 검색\")"))
        XCTAssertTrue(screen.contains(".accessibilityHint(\"단축키, 모델, 백업처럼 바꾸려는 설정을 검색합니다\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"기본 입력 유형\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"AI 연결 방식\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"Codex CLI 실행 파일\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"API 기본 URL\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"기본 모델\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"API 키\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"AI 연결 상태: \\(model.accountMessage)\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"API 키 상태: \\(message)\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"모델 목록 상태: \\(model.modelCatalogMessage)\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"\\(model.aiConnectionSummary.title). \\(model.aiConnectionSummary.detail)\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"\\(jobTitle(type)) 모델 직접 지정\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"\\(jobTitle(type)) 모델\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"\\(jobTitle(type)) 사고 수준\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"\\(jobTitle(type)) 스킬\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"\\(jobTitle(type)) 프롬프트 편집\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"백업 위치: \\(backups.backupLocationLabel)\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"백업 상태: \\(backups.lastSuccessLabel)\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"월요일 검토 알림 시각, HH:mm\")"))
        XCTAssertTrue(screen.contains(".accessibilityHint(\"24시간제 시:분 형식, 예: 09:00\")"))
        XCTAssertTrue(screen.contains(".accessibilityHint(\"\\(range) 범위의 숫자를 입력합니다\")"))
        XCTAssertTrue(screen.contains(".accessibilityHint(\"\\(jobTitle(type)) 지침과 출력 예시를 편집합니다\")"))
        XCTAssertTrue(screen.contains(".accessibilityHint(\"켜면 선택한 공급자에 일반 기록을 전송합니다. Secret은 제외합니다.\")"))

        for tooltip in [
            "단축키, 모델, 백업처럼 바꾸려는 설정 검색",
            "빠른 입력을 열 때 처음 표시할 입력 유형",
            "DeepSeek 호환 API 주소와 기본 모델을 채웁니다",
            "OpenAI 호환 API의 기본 주소",
            "작업별 모델을 지정하지 않았을 때 사용할 기본 모델",
            "현재 API 주소의 Keychain에 저장할 API 키",
            "\\(jobTitle(type)) 모델 선택 · 저장 후 다음 AI 작업부터 적용",
            "\\(jobTitle(type)) 사고 수준 선택 · 저장 후 다음 AI 작업부터 적용",
            "\\(jobTitle(type)) 지침과 출력 예시 편집",
            "24시간제 HH:mm · 업무 시간대 \\(model.draft.timeZoneIdentifier) 기준",
            "\\(title) · \\(range)",
        ] {
            XCTAssertTrue(screen.contains(".worklogHelp(\"\(tooltip)\")"), "툴팁 누락: \(tooltip)")
        }

        let apiKeyStart = try XCTUnwrap(screen.range(of: "@ViewBuilder private var apiKeyActions: some View"))
        let apiKeyBlock = String(screen[apiKeyStart.upperBound...].prefix(900))
        XCTAssertTrue(apiKeyBlock.contains(".focusable()"))
        XCTAssertTrue(apiKeyBlock.contains(".worklogKeyboardActivation"))
        XCTAssertTrue(screen.contains(".worklogKeyboardActivation(useDeepSeekPreset)"))
        XCTAssertTrue(screen.contains(".worklogKeyboardActivation { confirmsDeleteAPIKey = true }"))
        XCTAssertTrue(screen.contains(".accessibilityElement(children: .combine)"),
                      "AI 연결 요약은 아이콘과 제목·설명을 한 요소로 읽는다")
    }

    func testSettingsSecretSectionPreservesIsolationAndContract() throws {
        let screen = try source("Sources/WorkLogApp/SettingsScreen.swift")
        let start = try XCTUnwrap(screen.range(of: "private var secretSection: some View"))
        let end = try XCTUnwrap(screen.range(of: "private var reminderSection: some View", range: start.upperBound..<screen.endIndex))
        let section = String(screen[start.lowerBound..<end.lowerBound])

        XCTAssertTrue(section.contains("numberField(\"미사용 시 자동 잠금\", value: $model.draft.secretIdleLockMinutes, unit: \"분\", range: \"1~1440분\")"))
        XCTAssertTrue(section.contains("numberField(\"복사 후 클립보드 지우기\", value: $model.draft.clipboardClearSeconds, unit: \"초\", range: \"10~3600초\")"))
        XCTAssertTrue(section.contains("Secret은 제목·그룹·key·값·이전 버전·초안까지 기기 안의 암호화 보관함에만 저장되며 AI 요청·일반 검색·진단 로그·일반 기록 저장소에는 포함되지 않습니다."),
                      "Secret 격리 안내를 유지한다")
        XCTAssertTrue(section.contains("앱이 복사한 항목이 그대로 남아 있을 때만 클립보드를 지웁니다. 다른 앱의 클립보드 이력이나 사본은 지우지 못합니다."))
        XCTAssertTrue(section.contains("Secret의 key와 값은 저장할 때 앞뒤 공백·탭·개행을 제거합니다. 내부 문자열은 그대로 보존합니다."))

        for token in ["URLSession", "NSURLConnection", "NWConnection", "AIProvider", "aiProvider",
                      "SecItem", "SecKeychain", "kSecClass", "print(", "NSLog", "os_log", "Logger"] {
            XCTAssertFalse(section.contains(token), "Secret 설정 영역에 \(token) 경로가 들어가면 안 된다")
        }
    }
}
