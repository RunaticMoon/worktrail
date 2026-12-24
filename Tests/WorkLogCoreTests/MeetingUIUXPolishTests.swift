import XCTest
@testable import WorkLogCore

/// Cycle 9 회의록 핵심 동선(녹음·전사·요약·검토) UI 정리 회귀 검사.
///
/// App 타깃은 이 테스트 타깃에서 직접 import할 수 없으므로, 기존 저장소의
/// 소스 구조 검사 방식(AcceptanceGapTests)과 동일하게 앱 소스를 읽어 최소 불변식을 확인한다.
/// 렌더링·VoiceOver 발화·실제 대비는 별도 macOS 화면 검증으로 구분한다.
final class MeetingUIUXPolishTests: XCTestCase {
    /// 테스트 저장소 루트(소스 구조 검사용).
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

    func testMeetingFlowWarningsRespectIncreasedContrastWithoutRawSemanticColors() throws {
        let audio = try source("Sources/WorkLogApp/MeetingAudioViews.swift")
        let screen = try source("Sources/WorkLogApp/MeetingsScreen.swift")

        for (path, text) in [("MeetingAudioViews.swift", audio), ("MeetingsScreen.swift", screen)] {
            for raw in [".foregroundStyle(.orange)", ".foregroundStyle(.red)", ".foregroundStyle(.green)"] {
                XCTAssertFalse(text.contains(raw),
                               "\(path)에 대비 높이기를 무시하는 \(raw)가 남아 있음")
            }
        }

        XCTAssertTrue(audio.contains("@Environment(\\.colorSchemeContrast) private var contrast"))
        XCTAssertTrue(audio.contains("struct MeetingWarningLabel"))
        XCTAssertTrue(audio.contains("contrast == .increased ? WorkLogTheme.text : tone.color"))
        XCTAssertTrue(audio.contains("StatusTone.danger.color"))
        XCTAssertTrue(screen.contains("MeetingWarningLabel("))
        XCTAssertTrue(screen.contains("tone: .danger"))
    }

    func testRecordingLibraryFormatsDateWithWorkCalendarAndSharedDuration() throws {
        let audio = try source("Sources/WorkLogApp/MeetingAudioViews.swift")

        XCTAssertTrue(audio.contains("KoreanDateLabel.monthDayWeekday(model.calendar.workDate(of: date)"))
        XCTAssertTrue(audio.contains("Locale(identifier: \"ko_KR\")"))
        XCTAssertTrue(audio.contains("calendar: model.calendar.calendar"))
        XCTAssertTrue(audio.contains("timeZone: model.calendar.timeZone"))
        XCTAssertFalse(audio.contains("Text(recording.startedAt, format:"),
                       "보관한 녹음 날짜가 시스템 로케일·시간대에 따라 달라지면 안 된다")
        XCTAssertFalse(audio.contains("private func meetingDuration"),
                       "회의 시간 표기는 MeetingTimeText.duration 하나만 사용한다")
        XCTAssertTrue(audio.contains("MeetingTimeText.duration("))
    }

    func testRecordingTimestampDayUsesSeoulCalendar() throws {
        let calendar = WorkCalendar(timeZone: TimeZone(identifier: "Asia/Seoul")!)
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-04T15:30:00Z"))
        let workDate = calendar.workDate(of: instant)
        XCTAssertEqual(workDate, WorkDate("2026-10-05"), "UTC 밤 기록도 KST 업무일로 표시한다")
        XCTAssertEqual(KoreanDateLabel.monthDayWeekday(workDate, calendar: calendar, includeYear: true),
                       "2026년 10월 5일(월)")
    }

    func testMeetingEditorsUseFlexibleWidthsAndGuardIMEComposition() throws {
        let audio = try source("Sources/WorkLogApp/MeetingAudioViews.swift")
        let screen = try source("Sources/WorkLogApp/MeetingsScreen.swift")

        XCTAssertFalse(audio.contains(".frame(width: 560)"))
        XCTAssertFalse(audio.contains(".frame(width: 420)"))
        XCTAssertTrue(audio.contains(".frame(minWidth: 380, idealWidth: 560, maxWidth: 680)"))
        XCTAssertTrue(audio.contains(".frame(minWidth: 320, idealWidth: 420, maxWidth: 560)"))
        XCTAssertFalse(screen.contains(".frame(width: 560, height: 440)"))
        XCTAssertTrue(screen.contains(".frame(minWidth: 420, idealWidth: 560, maxWidth: 680"),
                      "메모 선택 시트는 좁은 창과 큰 글자에서도 잘리지 않아야 한다")
        let imeGuards = audio.components(separatedBy: "guard !worklogHasMarkedText else { return }").count - 1
        XCTAssertGreaterThanOrEqual(imeGuards, 2, "전사 구간·화자 이름 저장이 IME 조합 중 확정되지 않아야 한다")
        let memoGuards = screen.components(separatedBy: "guard !worklogHasMarkedText else { return }").count - 1
        XCTAssertGreaterThanOrEqual(memoGuards, 1, "메모 선택 저장이 IME 조합 중 확정되지 않아야 한다")
    }

    func testMeetingProgressIndicatorsAndNarrowRowsWrap() throws {
        let screen = try source("Sources/WorkLogApp/MeetingsScreen.swift")
        let audio = try source("Sources/WorkLogApp/MeetingAudioViews.swift")

        XCTAssertFalse(screen.contains("ProgressView().controlSize(.small);"),
                       "요약 중 스피너는 장식으로 숨겨 VoiceOver 중복 발화를 막는다")
        XCTAssertTrue(screen.contains("ProgressView().controlSize(.small).accessibilityHidden(true)"))
        XCTAssertTrue(screen.contains("ViewThatFits(in: .horizontal)"))
        XCTAssertTrue(audio.contains("ViewThatFits(in: .horizontal)"))
        XCTAssertTrue(audio.contains("MeetingWarningLabel(message:"))
    }
}
