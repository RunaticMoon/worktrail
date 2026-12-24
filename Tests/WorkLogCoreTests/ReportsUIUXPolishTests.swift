import XCTest
@testable import WorkLogCore

/// Cycle 9 주간보고(submission)·성과자료(performance)·리포트 보관함 전환 동선 UI 정리 회귀 검사.
///
/// App 타깃은 이 테스트 타깃에서 직접 import할 수 없으므로, 기존 저장소의
/// 소스 구조 검사 방식(SecretsUIUXPolishTests, MeetingUIUXPolishTests)과 동일하게
/// 앱 소스를 읽어 최소 불변식을 확인한다. 렌더링·VoiceOver 발화·실제 대비는
/// 별도 macOS 화면 검증으로 구분한다.
final class ReportsUIUXPolishTests: XCTestCase {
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

    private func reportUISources() throws -> [(String, String)] {
        try [
            ("ReportsScreen.swift", source("Sources/WorkLogApp/ReportsScreen.swift")),
            ("ReportLibraryScreen.swift", source("Sources/WorkLogApp/ReportLibraryScreen.swift")),
            ("ReportEvidenceViews.swift", source("Sources/WorkLogApp/ReportEvidenceViews.swift")),
            ("ReportDiffView.swift", source("Sources/WorkLogApp/ReportDiffView.swift")),
            ("SubmissionReportRichView.swift", source("Sources/WorkLogApp/SubmissionReportRichView.swift")),
            ("MarkdownDocumentView.swift", source("Sources/WorkLogApp/MarkdownDocumentView.swift")),
        ]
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

    func testReportScreensUseThemeAndHonorIncreasedContrast() throws {
        for (name, text) in try reportUISources() {
            for raw in [".foregroundStyle(.secondary)", ".foregroundStyle(.orange)",
                        ".foregroundStyle(.red)", ".foregroundStyle(.green)"] {
                XCTAssertFalse(text.contains(raw), "\(name)에 대비 높이기·테마를 무시하는 \(raw)가 남아 있음")
            }
        }
        let screen = try source("Sources/WorkLogApp/ReportsScreen.swift")
        let library = try source("Sources/WorkLogApp/ReportLibraryScreen.swift")
        let diff = try source("Sources/WorkLogApp/ReportDiffView.swift")
        let quiz = try source("Sources/WorkLogApp/QuizCard.swift")

        XCTAssertTrue(screen.contains("@Environment(\\.colorSchemeContrast) private var contrast"))
        XCTAssertTrue(screen.contains("WorkLogTheme.outlineColor(for: contrast)"))
        XCTAssertTrue(screen.contains("contrast == .increased ? WorkLogTheme.text : StatusTone.warning.color"))
        XCTAssertTrue(screen.contains("ProgressView().controlSize(.small).accessibilityHidden(true)"),
                      "초안 생성 스피너는 장식으로 숨겨 VoiceOver 중복 발화를 막는다")
        XCTAssertTrue(quiz.contains("ProgressView().controlSize(.small).accessibilityHidden(true)"),
                      "보충 질문 생성 스피너는 장식으로 숨긴다")
        XCTAssertTrue(library.contains(".foregroundStyle(WorkLogTheme.muted)"))
        XCTAssertTrue(diff.contains("contrast == .increased ? WorkLogTheme.text : StatusTone.success.color"))
        XCTAssertTrue(diff.contains("contrast == .increased ? WorkLogTheme.text : StatusTone.danger.color"))
    }

    func testReportHeadersUseSharedScreenHeaderAndFlexibleLayouts() throws {
        let screen = try source("Sources/WorkLogApp/ReportsScreen.swift")
        let library = try source("Sources/WorkLogApp/ReportLibraryScreen.swift")
        let evidence = try source("Sources/WorkLogApp/ReportEvidenceViews.swift")

        XCTAssertTrue(screen.contains("ScreenHeader(title: title, purpose: isWeekly ? \"팀 제출용\" : \"성과평가용 상세 기록\")"),
                      "주간보고·성과자료 헤더는 공용 ScreenHeader의 목적 부제와 줄바꿈 규칙을 따른다")
        XCTAssertTrue(screen.contains("팀 제출용") && screen.contains("성과평가용 상세 기록"))
        for fixed in [".frame(width: 420)", ".frame(width: 160)", ".frame(width: 150)"] {
            XCTAssertFalse(screen.contains(fixed), "고정 폭 \(fixed)은 좁은 창과 큰 글자에서 잘린다")
        }
        XCTAssertFalse(evidence.contains(".frame(width: 460)"),
                       "근거 팝오버는 고정 폭 대신 유연 폭을 쓴다")
        XCTAssertTrue(screen.contains(".frame(minWidth: 150, idealWidth: 180, maxWidth: 240)"))
        XCTAssertTrue(screen.contains(".frame(minWidth: 150, idealWidth: 170, maxWidth: 240)"))
        XCTAssertTrue(screen.contains(".frame(minWidth: 320, idealWidth: 420, maxWidth: 560)"))
        XCTAssertTrue(screen.contains(".frame(minWidth: 240, idealWidth: 300, maxWidth: 380)"))
        XCTAssertTrue(screen.contains("// Keep the saved-report range on its own row so dates never truncate at 960pt."))
        XCTAssertTrue(screen.contains("reportHistory\n            ViewThatFits(in: .horizontal)"),
                      "저장한 보고서 선택은 기간이 잘리지 않도록 별도 행을 쓴다")
        XCTAssertTrue(evidence.contains(".frame(minWidth: 360, idealWidth: 460, maxWidth: 560,"))
        XCTAssertTrue(screen.contains("ViewThatFits(in: .horizontal)"))
        XCTAssertTrue(screen.contains("WorkDatePicker(title: \"기준일\", value: $model.performanceDate, calendar: calendar)\n            .fixedSize(horizontal: true, vertical: false)"),
                      "기준일 라벨이 좁은 폭에서 세로로 찌그러지지 않게 고정 폭을 유지하고 ViewThatFits가 줄을 나눈다")
        XCTAssertGreaterThanOrEqual(screen.components(separatedBy: "ViewThatFits(in: .horizontal)").count - 1, 12,
                                    "상단 버전 행·성과자료 기간 이동·평가 기간 폼은 좁은 폭에서 세로로 나뉜다")
        XCTAssertTrue(library.contains("ViewThatFits(in: .horizontal)"))
    }

    func testReportEvidenceAndLibraryDatesUseWorkCalendarAndKoreanLabels() throws {
        let screen = try source("Sources/WorkLogApp/ReportsScreen.swift")
        let library = try source("Sources/WorkLogApp/ReportLibraryScreen.swift")
        let evidence = try source("Sources/WorkLogApp/ReportEvidenceViews.swift")
        let markdown = try source("Sources/WorkLogApp/MarkdownDocumentView.swift")
        let root = try source("Sources/WorkLogApp/AppRootView.swift")
        let plan = try source("Sources/WorkLogApp/PlanScreen.swift")
        let quiz = try source("Sources/WorkLogApp/QuizCard.swift")

        XCTAssertTrue(library.contains("let calendar: WorkCalendar"))
        XCTAssertTrue(library.contains("KoreanDateLabel.monthDayWeekday(range.start, calendar: calendar, includeYear: true)"))
        XCTAssertTrue(library.contains("KoreanDateLabel.range(range, calendar: calendar, includeYear: true)"))
        XCTAssertTrue(root.contains("ReportLibraryScreen(model: library, calendar: environment.calendar,"),
                      "보관함에도 화면의 WorkCalendar를 명시적으로 전달한다")

        XCTAssertTrue(evidence.contains("let calendar: WorkCalendar"))
        XCTAssertFalse(evidence.contains("WorkCalendar()"), "근거 팝오버가 기본 달력을 따로 만들면 안 된다")
        XCTAssertTrue(evidence.contains("KoreanDateLabel.monthDayWeekday(date, calendar: calendar, includeYear: false)"))
        XCTAssertFalse(evidence.contains("date.month)"), "성과자료 목록 줄 날짜는 한국어 날짜 형식을 쓴다")
        XCTAssertTrue(evidence.contains("ReportEvidenceList(ids: ids, context: context, calendar: calendar)"))

        XCTAssertTrue(screen.contains("context: model.readingContext, calendar: calendar"))
        XCTAssertTrue(library.contains("context: item.latestVersion.map(model.readingContext(for:)), calendar: calendar"))
        XCTAssertTrue(markdown.contains("let calendar: WorkCalendar"))
        XCTAssertTrue(markdown.contains("MarkdownBlockView(block: document.value[index], context: context, calendar: calendar)"))
        XCTAssertTrue(markdown.contains("ReportListLineView(line: ReportListLine.parse(text, context: context), context: context,"))
        XCTAssertTrue(markdown.contains("calendar: calendar)"))

        assertEveryCall("WorkDatePicker(", in: screen, contains: "calendar: calendar", window: 500)
        for (name, text) in [("ReportsScreen.swift", screen), ("PlanScreen.swift", plan), ("QuizCard.swift", quiz)] {
            assertEveryCall("ReportRangeLabel(", in: text, contains: "calendar: calendar", window: 240)
            _ = name
        }

        let calendar = WorkCalendar(timeZone: TimeZone(identifier: "Asia/Seoul")!)
        let monday = WorkDate("2026-10-05")!
        let periods = Periods(calendar: calendar)
        let performanceWeek = periods.range(.weekly, containing: monday)
        let targetReportWeek = calendar.adding(days: 7, to: periods.weekStart(containing: performanceWeek.start))
        XCTAssertEqual(periods.submissionWeek(reportDate: targetReportWeek).previous, performanceWeek,
                       "성과자료 주간 기간을 실적으로 다루는 주간보고 보고 주를 계산한다")
        XCTAssertEqual(KoreanDateLabel.range(performanceWeek, calendar: calendar, includeYear: true),
                       "2026년 10월 5일(월) ~ 10월 11일(일)")
    }

    func testReportTransitionsKeepFamiliesSeparateAndPreserveDrafts() throws {
        let screen = try source("Sources/WorkLogApp/ReportsScreen.swift")
        let library = try source("Sources/WorkLogApp/ReportLibraryScreen.swift")
        let root = try source("Sources/WorkLogApp/AppRootView.swift")
        let controller = try source("Sources/WorkLogApp/AppController.swift")

        XCTAssertTrue(screen.contains("ReportWorkspace(model: model, family: .submission"))
        XCTAssertTrue(screen.contains("ReportWorkspace(model: model, family: .performance"))
        XCTAssertTrue(screen.contains("private var selectionLocked: Bool { model.isGenerating || model.hasChanges }"))
        XCTAssertTrue(screen.contains("guard !isPreparingScreen, !model.isGenerating, !model.hasChanges else { return }"))
        XCTAssertTrue(screen.contains("private var familyTransitionNotice: some View"))
        XCTAssertTrue(screen.contains("weeklyReportTargetDate()"))
        XCTAssertTrue(screen.contains(".worklogHelp(weeklyReportHelp)"))
        XCTAssertTrue(screen.contains("return calendar.adding(days: 7, to: weekStart)"),
                      "주간보고의 실적 주(직전 주)와 성과자료 주간 기간이 같은 보고 주로 이어져야 한다")
        XCTAssertTrue(screen.contains("이 기간을 지난주 실적으로 다루는 주간보고 보기"))
        XCTAssertTrue(screen.contains("이 기간 시작일이 속한 주의 주간보고 보기"),
                      "월간·분기·평가 기간 전환은 시작일이 속한 주만 연결됨을 안내한다")
        XCTAssertTrue(screen.contains("지난주 실적 기간의 성과자료 보기"))
        XCTAssertGreaterThanOrEqual(screen.components(separatedBy: "guard !worklogHasMarkedText").count - 1, 2,
                                    "저장·미리보기 전환이 IME 조합 중 확정되지 않아야 한다")
        XCTAssertGreaterThanOrEqual(library.components(separatedBy: "!worklogHasMarkedText").count - 1, 2,
                                    "보관함의 기간 이동·Return 처리가 IME 조합 중 실행되지 않아야 한다")

        XCTAssertTrue(root.contains("WeeklyReportScreen(model: reports, plan: plan, quiz: quiz, calendar: environment.calendar,"))
        XCTAssertTrue(root.contains("PerformanceReportScreen(model: reports, calendar: environment.calendar,"))
        XCTAssertTrue(controller.contains("private func reportEditor(for family: ReportFamily)"))
        XCTAssertTrue(controller.contains("guard !reports.isGenerating, !reports.hasChanges else {"))
        XCTAssertTrue(controller.contains("guard let environment, let reports = reportEditor(for: family) else { return }"),
                      "계열 전환은 편집 중이거나 생성 중인 기존 보고서를 보존한다")
        XCTAssertTrue(controller.contains("리포트 작업을 마치거나 본문 변경을 저장한 뒤 다른 버전을 여세요."))
    }

    func testReportLibraryStatesMatchEditorsAndExplainEmptyPeriods() throws {
        let library = try source("Sources/WorkLogApp/ReportLibraryScreen.swift")

        XCTAssertTrue(library.contains("private func stateSymbol(_ state: ReportVersionState?) -> String"))
        XCTAssertTrue(library.contains("private func stateTone(_ state: ReportVersionState?) -> StatusTone"))
        XCTAssertTrue(library.contains("case .draft: return .info"))
        XCTAssertTrue(library.contains("case .edited: return .warning"))
        XCTAssertTrue(library.contains("case .confirmed: return .success"))
        XCTAssertTrue(library.contains("StatusBadge(label: item.stateLabel, systemImage: stateSymbol(item.latestVersion?.state),"))
        XCTAssertTrue(library.contains("tone: stateTone(item.latestVersion?.state))"),
                      "보관함 상태 배지 톤이 편집 화면의 초안/수정본/확정본 표기와 같아야 한다")
        XCTAssertGreaterThanOrEqual(library.components(separatedBy: "Text(displayPeriodLabel(item))").count - 1, 2,
                                    "목록과 상세 제목이 같은 한국어 기간 라벨을 쓴다")
        XCTAssertTrue(library.contains("private func displayPeriodLabel(_ item: ReportLibraryItem) -> String"))
        XCTAssertTrue(library.contains("rowAccessibilityLabel") && library.contains("displayPeriodLabel(item)"))
        XCTAssertTrue(library.contains(".accessibilityLabel(\"위아래 화살표로 선택, Return으로 편집 화면에서 열기\")"))
        XCTAssertTrue(library.contains("private var emptyLibraryDetail: String"))
        XCTAssertTrue(library.contains("주간보고 화면에서 이번 주 제출용 초안을 만들 수 있습니다."))
        XCTAssertTrue(library.contains("성과자료에서 이 기간의 상세 성과 리포트를 만들 수 있습니다."))
        XCTAssertTrue(library.contains("리포트 상태는 바뀌지 않습니다"))
        XCTAssertTrue(library.contains("성과자료 화면에서 \\(periodTitle(model.periodType)) 리포트 만들기"))
        XCTAssertTrue(library.contains("주간보고 화면에서 제출용 초안 만들기"))
    }

    func testReportEmptyStatesAndFeedbackGiveClearNextActions() throws {
        let screen = try source("Sources/WorkLogApp/ReportsScreen.swift")
        let evidence = try source("Sources/WorkLogApp/ReportEvidenceViews.swift")
        let diff = try source("Sources/WorkLogApp/ReportDiffView.swift")

        XCTAssertTrue(screen.contains("편집(⌘E)으로 내용을 추가하거나 아래에서 새 초안을 만들 수 있습니다."),
                      "빈 본문에서 다음 행동을 안내한다")
        XCTAssertTrue(screen.contains("지난주 기록과 이번 주 확정 계획으로 초안을 준비합니다."))
        XCTAssertTrue(screen.contains("기간을 선택하고 아래에서 초안을 만드세요."))
        XCTAssertTrue(screen.contains("이 기간에 저장한 보고서가 없습니다."))
        XCTAssertTrue(screen.contains("보고서 초안 생성 중…"))
        XCTAssertTrue(screen.contains("accessibilityLabel(\"보고서 버전\")"))
        XCTAssertTrue(screen.contains("worklogHelp(\"저장한 버전 선택 · 이전 버전과 확정본은 보존됩니다\")"))
        XCTAssertTrue(screen.contains("worklogHelp(\"새 평가 기간을 제안하고 저장\")"))
        XCTAssertTrue(screen.contains("worklogHelp(\"새 평가 기간 입력 닫기\")"))
        XCTAssertTrue(screen.contains("worklogHelp(\"입력한 기간의 유효성과 경계 확인\")"))
        XCTAssertTrue(screen.contains("worklogHelp(\"제안한 평가 기간을 저장하고 성과자료에서 선택\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"평가 기간 오류: \\(error)\")"))
        XCTAssertTrue(screen.contains(".fixedSize(horizontal: false, vertical: true)"))

        XCTAssertTrue(screen.contains("지난주 실제 활동과 일요일 종료 상태"))
        XCTAssertTrue(screen.contains("사용자가 확정한 이번 주 계획 · 착수나 완료와 별개"))
        XCTAssertTrue(evidence.contains("accessibilityHint(\"이 문장의 근거 원문을 팝오버로 표시합니다\")"))
        XCTAssertTrue(diff.contains("Text(\"비교할 본문이 없습니다.\").foregroundStyle(WorkLogTheme.muted)"))
        XCTAssertTrue(screen.contains("worklogHelp(\"이전 기간의 보고서 선택\")"))
        XCTAssertTrue(screen.contains(".accessibilityLabel(\"저장한 보고서 선택\")"))
    }
}
