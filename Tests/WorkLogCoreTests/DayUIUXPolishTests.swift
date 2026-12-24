import XCTest
@testable import WorkLogCore

/// Cycle 10 오늘 화면(DayScreen) 날짜·시간 통일과 좁은 폭·대비 높이기·접근성 정리 회귀 검사.
///
/// App 타깃은 이 테스트 타깃에서 직접 import할 수 없으므로, 기존 저장소의
/// 소스 구조 검사 방식(SecretsUIUXPolishTests, ReportsUIUXPolishTests)과 동일하게
/// 앱 소스를 읽어 최소 불변식을 확인한다. 실제 렌더링·VoiceOver 발화·실제 대비·200% 확대는
/// 별도 macOS 화면 검증으로 구분한다.
final class DayUIUXPolishTests: XCTestCase {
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

    private func assertEveryCall(_ marker: String, in text: String, contains required: String,
                                 window: Int, file: StaticString = #filePath, line: UInt = #line) {
        var searchStart = text.startIndex
        var found = 0
        while let range = text.range(of: marker, range: searchStart..<text.endIndex) {
            found += 1
            let end = text.index(range.lowerBound, offsetBy: window, limitedBy: text.endIndex) ?? text.endIndex
            let call = text[range.lowerBound..<end]
            XCTAssertTrue(call.contains(required),
                          "\(marker) 호출에 \(required)가 없습니다: \(call.prefix(120))",
                          file: file, line: line)
            searchStart = range.upperBound
        }
        XCTAssertGreaterThan(found, 0, "\(marker) 호출을 찾지 못했습니다", file: file, line: line)
    }

    func testDayScreenUsesWorkCalendarKoreanDateAndTimeFormatting() throws {
        let screen = try source("Sources/WorkLogApp/DayScreen.swift")

        XCTAssertFalse(screen.contains("style: .date"), "시스템 .date 표기를 남기면 안 된다")
        XCTAssertFalse(screen.contains("style: .time"), "시스템 .time 표기를 남기면 안 된다")
        XCTAssertFalse(screen.contains(".environment(\\.timeZone, calendar.timeZone)"),
                       "timeZone만 환경으로 주입하면 calendar·locale이 시스템 값을 따른다")
        XCTAssertFalse(screen.contains("DateFormatter"), "화면 로컬 DateFormatter를 새로 만들지 않는다")

        XCTAssertTrue(screen.contains("private func koreanTime(_ date: Date) -> String"))
        XCTAssertTrue(screen.contains("private func koreanDateTime(_ date: Date) -> String"))
        XCTAssertTrue(screen.contains("Date.FormatStyle(date: .omitted, time: .shortened,"))
        XCTAssertTrue(screen.contains("locale: Locale(identifier: \"ko_KR\")"))
        XCTAssertTrue(screen.contains("calendar: calendar.calendar"))
        XCTAssertTrue(screen.contains("timeZone: calendar.timeZone"))
        XCTAssertTrue(screen.contains("KoreanDateLabel.monthDayWeekday(calendar.workDate(of: date), calendar: calendar,"),
                      "날짜는 WorkCalendar 업무일 기준 한국어 표기를 쓴다")

        XCTAssertTrue(screen.contains("Text(koreanDateTime(summary.createdAt))"))
        XCTAssertTrue(screen.contains("Text(koreanTime(time))"))
        XCTAssertTrue(screen.contains("Text(koreanTime(record.occurredAt))"))

        assertEveryCall("DatePicker(", in: screen, contains: "calendar: calendar", window: 260)

        let picker = try source("Sources/WorkLogApp/AppRootView.swift")
        XCTAssertTrue(picker.contains(".environment(\\.calendar, calendar.calendar)"))
        XCTAssertTrue(picker.contains(".environment(\\.timeZone, calendar.timeZone)"))
        XCTAssertTrue(picker.contains("Locale(identifier: \"ko_KR\")"))
    }

    func testKoreanDateTimeRuleUsesSeoulCalendarAcrossDayBoundary() throws {
        let calendar = WorkCalendar(timeZone: TimeZone(identifier: "Asia/Seoul")!)
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-04T15:30:00Z"))

        XCTAssertEqual(calendar.workDate(of: instant), WorkDate("2026-10-05"))
        XCTAssertEqual(KoreanDateLabel.monthDayWeekday(calendar.workDate(of: instant), calendar: calendar, includeYear: true),
                       "2026년 10월 5일(월)")
        XCTAssertEqual(calendar.calendar.component(.hour, from: instant), 0)
        XCTAssertEqual(calendar.calendar.component(.minute, from: instant), 30)

        let time = instant.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
                                                      locale: Locale(identifier: "ko_KR"),
                                                      calendar: calendar.calendar,
                                                      timeZone: calendar.timeZone))
        XCTAssertTrue(time.contains("30"), "KST 00:30을 표시해야 한다: \(time)")
        XCTAssertFalse(time.contains("15:30"), "UTC 시각이 그대로 노출되면 안 된다: \(time)")
    }

    func testDayScreenHonorsIncreasedContrastAndWrapsNarrowLayouts() throws {
        let screen = try source("Sources/WorkLogApp/DayScreen.swift")

        for raw in [".foregroundStyle(.secondary)", ".foregroundStyle(.orange)",
                    ".foregroundStyle(.red)", ".foregroundStyle(.green)"] {
            XCTAssertFalse(screen.contains(raw), "대비 높이기·테마를 무시하는 \(raw)가 남아 있음")
        }
        XCTAssertTrue(screen.contains("@Environment(\\.colorSchemeContrast) private var contrast"))
        XCTAssertTrue(screen.contains("private var mutedText: Color"))
        XCTAssertTrue(screen.contains("contrast == .increased ? WorkLogTheme.text : WorkLogTheme.muted"))
        XCTAssertTrue(screen.contains("contrast == .increased ? WorkLogTheme.text : StatusTone.warning.color"))
        XCTAssertTrue(screen.contains("contrast == .increased ? WorkLogTheme.text : row.status.badgeTone.color"))

        XCTAssertTrue(screen.contains("private struct DayFlowLayout: Layout"),
                      "요약 칩과 업무 메타데이터는 좁은 폭에서 다음 줄로 감긴다")
        XCTAssertTrue(screen.contains("DayFlowLayout(spacing: 8)"))
        XCTAssertTrue(screen.contains("DayFlowLayout(spacing: 12)"))
        XCTAssertGreaterThanOrEqual(screen.components(separatedBy: "ViewThatFits(in: .horizontal)").count - 1, 7,
                                    "상단 날짜·요약·AI 정리 헤더·주간 링크·업무 헤더는 좁은 폭에서 세로로 나뉜다")
        XCTAssertFalse(screen.contains(".frame(width:"), "고정 폭 프레임을 쓰지 않는다")
        XCTAssertTrue(screen.contains(".fixedSize(horizontal: false, vertical: true)"))
        XCTAssertTrue(screen.contains("Text(summary.content)"),
                      "AI 정리 본문을 유지한다")
        XCTAssertTrue(screen.contains(".multilineTextAlignment(.leading)"))
    }

    func testDayScreenExposesTooltipsAndVoiceOverLabels() throws {
        let screen = try source("Sources/WorkLogApp/DayScreen.swift")

        XCTAssertTrue(screen.contains(".accessibilityLabel(\"AI 정리 생성 시각, \\(koreanDateTime(summary.createdAt))\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"단축키: Command 여는 대괄호 또는 닫는 대괄호 날짜 이동, Command T 오늘, Control Tab 영역 전환, 위아래 화살표 선택, Return 열기\")"))
        XCTAssertTrue(screen.contains(".accessibilityHint(\"켜면 보류·취소 업무를 목록에 표시합니다\")"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"보류·취소 업무를 업무 상태 목록에 포함\")"))
        XCTAssertTrue(screen.contains(".accessibilityHint(isActive ? \"업무 상태 필터 해제\" : \"업무 상태에서 이 조건만 표시\")"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"업무 상세 열기\")"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"메모 상세 열기\")"))
        XCTAssertTrue(screen.contains(".worklogHelp(\"메모 원문 열기 · 업무 연결\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"메모 원문 열기, 업무 연결\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"\\(presentation.sourceName) 활동, \\(koreanTime(record.occurredAt)), \\(presentation.headline)\""),
                      "수집 활동 VoiceOver 라벨에 WorkCalendar 기준 시각을 포함한다")
        XCTAssertTrue(screen.contains(".accessibilityHint(\"Return으로 수집 활동 상세 열기\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(taskRowAccessibilityLabel(row, in: box))"))
        XCTAssertGreaterThanOrEqual(screen.components(separatedBy: ".accessibilityHidden(true)").count - 1, 4,
                                    "장식 아이콘은 VoiceOver에서 숨긴다")
    }
}
