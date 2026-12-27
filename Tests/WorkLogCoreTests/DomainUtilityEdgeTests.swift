import XCTest
@testable import WorkLogCore

/// WorkDate/WorkCalendar, KoreanDateLabel, StatusRules, PlanNormalizer, LinkExtractor, LineDiff 경계 테스트.
final class DomainUtilityEdgeTests: XCTestCase {
    private let kst = WorkCalendar()

    private func instant(_ year: Int, _ month: Int, _ day: Int,
                         _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        var comps = DateComponents()
        comps.year = year; comps.month = month; comps.day = day
        comps.hour = hour; comps.minute = minute; comps.second = second
        comps.calendar = kst.calendar
        comps.timeZone = kst.timeZone
        return kst.calendar.date(from: comps)!
    }

    // MARK: - WorkDate / WorkCalendar (Asia/Seoul)

    func testKSTMidnightAssignsWorkDateToNewDay() {
        XCTAssertEqual(kst.workDate(of: instant(2024, 2, 28, 23, 59, 59)), WorkDate("2024-02-28"))
        XCTAssertEqual(kst.workDate(of: instant(2024, 2, 29, 0, 0, 0)), WorkDate("2024-02-29"))
        XCTAssertEqual(kst.workDate(of: instant(2024, 2, 29, 23, 59, 59)), WorkDate("2024-02-29"))
        XCTAssertEqual(kst.workDate(of: instant(2024, 3, 1, 0, 0, 0)), WorkDate("2024-03-01"))
        // UTC로는 아직 같은 날이어도 KST 자정 기준으로 다음 날이 된다.
        XCTAssertEqual(kst.workDate(of: instant(2024, 2, 29, 0, 0, 0).addingTimeInterval(-1)), WorkDate("2024-02-28"))
        let calendarUTC = WorkCalendar(timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(calendarUTC.workDate(of: instant(2024, 2, 29, 0, 0, 0)), WorkDate("2024-02-28"))
    }

    func testLeapYearMonthEndAndYearTransitionArithmetic() {
        XCTAssertEqual(kst.adding(days: 1, to: WorkDate("2024-02-28")!), WorkDate("2024-02-29"))
        XCTAssertEqual(kst.adding(days: 1, to: WorkDate("2024-02-29")!), WorkDate("2024-03-01"))
        XCTAssertEqual(kst.adding(days: 1, to: WorkDate("2023-02-28")!), WorkDate("2023-03-01"))
        XCTAssertEqual(kst.adding(days: 1, to: WorkDate("2024-01-31")!), WorkDate("2024-02-01"))
        XCTAssertEqual(kst.adding(days: 1, to: WorkDate("2024-12-31")!), WorkDate("2025-01-01"))
        XCTAssertEqual(kst.adding(days: -1, to: WorkDate("2025-01-01")!), WorkDate("2024-12-31"))
        XCTAssertEqual(kst.daysBetween(WorkDate("2024-02-28")!, WorkDate("2024-03-01")!), 2)
        XCTAssertEqual(kst.daysBetween(WorkDate("2024-12-31")!, WorkDate("2025-01-01")!), 1)
        XCTAssertEqual(kst.adding(months: 1, to: WorkDate("2024-01-31")!), WorkDate("2024-02-29"))
        XCTAssertLessThan(WorkDate("2024-12-31")!, WorkDate("2025-01-01")!)
    }

    func testWorkDateParsingRejectsImpossibleAndMalformedDates() {
        XCTAssertEqual(WorkDate("2024-02-29")?.iso, "2024-02-29")
        XCTAssertNil(WorkDate("2023-02-29"))
        XCTAssertNil(WorkDate("2024-02-30"))
        XCTAssertNil(WorkDate("2024-04-31"))
        XCTAssertNil(WorkDate("2024-13-01"))
        XCTAssertNil(WorkDate("2024-00-10"))
        XCTAssertNil(WorkDate("2024-1-1"))
        XCTAssertNil(WorkDate("2024-02-29T00:00"))
        XCTAssertNil(WorkDate(""))
    }

    // MARK: - KoreanDateLabel

    func testKoreanDateLabelYesterdayTodayTomorrowAcrossYearBoundaryInKST() {
        let today = kst.workDate(of: instant(2025, 1, 1, 0, 0, 0))
        XCTAssertEqual(today, WorkDate("2025-01-01"))
        let yesterday = kst.adding(days: -1, to: today)
        let tomorrow = kst.adding(days: 1, to: today)
        XCTAssertEqual(KoreanDateLabel.monthDayWeekday(yesterday, calendar: kst, includeYear: true),
                       "2024년 12월 31일(화)")
        XCTAssertEqual(KoreanDateLabel.monthDayWeekday(today, calendar: kst, includeYear: true),
                       "2025년 1월 1일(수)")
        XCTAssertEqual(KoreanDateLabel.monthDayWeekday(tomorrow, calendar: kst, includeYear: true),
                       "2025년 1월 2일(목)")
        XCTAssertEqual(KoreanDateLabel.monthDayWeekday(today, calendar: kst), "1월 1일(수)")
        XCTAssertEqual(KoreanDateLabel.weekdayName(0), "")
        XCTAssertEqual(KoreanDateLabel.weekdayName(8), "")
        XCTAssertEqual(KoreanDateLabel.weekdayName(7), "일")
    }

    func testKoreanDateLabelRangeMarksEndYearOnlyWhenCrossingYear() {
        let crossing = DateRange(start: WorkDate("2024-12-30")!, endExclusive: WorkDate("2025-01-06")!)
        XCTAssertEqual(KoreanDateLabel.range(crossing, calendar: kst, includeYear: true),
                       "2024년 12월 30일(월) ~ 2025년 1월 5일(일)")
        XCTAssertEqual(KoreanDateLabel.range(crossing, calendar: kst),
                       "12월 30일(월) ~ 1월 5일(일)")

        let sameYear = DateRange(start: WorkDate("2025-01-01")!, endExclusive: WorkDate("2025-01-08")!)
        XCTAssertEqual(KoreanDateLabel.range(sameYear, calendar: kst, includeYear: true),
                       "2025년 1월 1일(수) ~ 1월 7일(화)")

        // endExclusive가 다음 해 1월 1일이면 표시되는 마지막 날은 전날(같은 해)이다.
        let endsAtNewYear = DateRange(start: WorkDate("2024-12-30")!, endExclusive: WorkDate("2025-01-01")!)
        XCTAssertEqual(KoreanDateLabel.range(endsAtNewYear, calendar: kst, includeYear: true),
                       "2024년 12월 30일(월) ~ 12월 31일(화)")
    }

    // MARK: - StatusRules

    func testStatusRulesAllowsDocumentedTransitions() {
        func apply(_ from: TaskStatus?, _ kind: DomainEventKind, to: TaskStatus? = nil) -> Result<TaskStatus?, StatusRuleFailure> {
            StatusRules.apply(scopeType: .task, from: from, kind: kind, toStatus: to)
        }
        XCTAssertEqual(try? apply(.planned, .started).get(), .inProgress)
        XCTAssertEqual(try? apply(.planned, .paused).get(), .onHold)
        XCTAssertEqual(try? apply(.inProgress, .paused).get(), .onHold)
        XCTAssertEqual(try? apply(.onHold, .resumed).get(), .inProgress)
        XCTAssertEqual(try? apply(.cancelled, .resumed).get(), .inProgress)
        XCTAssertEqual(try? apply(.planned, .completed).get(), .completed)
        XCTAssertEqual(try? apply(.inProgress, .completed).get(), .completed)
        XCTAssertEqual(try? apply(.onHold, .completed).get(), .completed)
        XCTAssertEqual(try? apply(.completed, .reopened).get(), .inProgress)
        XCTAssertEqual(try? apply(.planned, .cancelled).get(), .cancelled)
        XCTAssertEqual(try? apply(.onHold, .cancelled).get(), .cancelled)
        XCTAssertEqual(try? apply(.cancelled, .replanned).get(), .planned)
        XCTAssertEqual(try? apply(.onHold, .replanned).get(), .planned)
        XCTAssertEqual(try? apply(nil, .created, to: .completed).get(), .completed)
    }

    func testStatusRulesRejectsDisallowedTransitionsAndCreationRules() {
        func fails(_ from: TaskStatus?, _ kind: DomainEventKind, to: TaskStatus? = nil,
                   scope: EventScopeType = .task) -> Bool {
            if case .failure = StatusRules.apply(scopeType: scope, from: from, kind: kind, toStatus: to) {
                return true
            }
            return false
        }
        // 허용되지 않는 전이
        XCTAssertTrue(fails(.planned, .resumed))
        XCTAssertTrue(fails(.planned, .reopened))
        XCTAssertTrue(fails(.planned, .replanned))
        XCTAssertTrue(fails(.inProgress, .started))
        XCTAssertTrue(fails(.inProgress, .resumed))
        XCTAssertTrue(fails(.inProgress, .replanned))
        XCTAssertTrue(fails(.completed, .started))
        XCTAssertTrue(fails(.completed, .paused))
        XCTAssertTrue(fails(.completed, .cancelled))
        XCTAssertTrue(fails(.completed, .completed))
        XCTAssertTrue(fails(.cancelled, .started))
        XCTAssertTrue(fails(.cancelled, .paused))
        XCTAssertTrue(fails(.cancelled, .completed))
        XCTAssertTrue(fails(.onHold, .started))
        // 생성 규칙
        XCTAssertTrue(fails(.planned, .created, to: .planned))
        XCTAssertTrue(fails(nil, .started, to: .inProgress))
        XCTAssertTrue(fails(nil, .created, to: nil))
        // toStatus 불일치
        XCTAssertTrue(fails(.planned, .started, to: .completed))
        // 비상태 사건
        XCTAssertEqual(try? StatusRules.apply(scopeType: .task, from: .planned,
                                              kind: .activityAdded, toStatus: nil).get(), .planned)
        XCTAssertTrue(fails(nil, .activityAdded, scope: .task))
        XCTAssertNil(try? StatusRules.apply(scopeType: .checklistItem, from: nil,
                                            kind: .activityAdded, toStatus: nil).get() ?? nil)
    }

    func testStatusRulesKeepsPerProjectStateIndependentFromTaskState() {
        // 같은 Task에 연결된 두 프로젝트 적용은 각자 상태를 가진다.
        let projectA = StatusRules.apply(scopeType: .taskProject, from: .inProgress,
                                         kind: .completed, toStatus: .completed)
        XCTAssertEqual(try projectA.get(), .completed)
        let projectB = StatusRules.apply(scopeType: .taskProject, from: .inProgress,
                                         kind: .paused, toStatus: .onHold)
        XCTAssertEqual(try projectB.get(), .onHold)
        // 프로젝트 적용은 from == nil이면 암묵적으로 planned로 본다.
        XCTAssertEqual(try StatusRules.apply(scopeType: .taskProject, from: nil,
                                             kind: .started, toStatus: .inProgress).get(), .inProgress)
        // 적용이 이미 있는데 created는 다시 허용하지 않는다.
        let duplicateCreate = StatusRules.apply(scopeType: .taskProject, from: .inProgress,
                                                kind: .created, toStatus: .planned)
        XCTAssertTrue(isFailure(duplicateCreate))
        // 프로젝트 적용 상태가 예정이어도 Task 자체는 진행 상태일 수 있다.
        let taskAfterProjectCompletion = StatusRules.apply(scopeType: .task, from: .inProgress,
                                                           kind: .paused, toStatus: .onHold)
        XCTAssertEqual(try taskAfterProjectCompletion.get(), .onHold)
    }

    func testStatusRulesChecklistTransitions() {
        XCTAssertEqual(try? StatusRules.apply(scopeType: .checklistItem, from: nil,
                                              kind: .completed, toStatus: .completed).get(), .completed)
        XCTAssertEqual(try? StatusRules.apply(scopeType: .checklistItem, from: .completed,
                                              kind: .reopened, toStatus: .planned).get(), .planned)
        if case .failure = StatusRules.apply(scopeType: .checklistItem, from: .planned,
                                             kind: .reopened, toStatus: .planned) {} else {
            XCTFail("예정 상태에서 reopened는 실패해야 한다")
        }
        if case .failure = StatusRules.apply(scopeType: .checklistItem, from: .inProgress,
                                             kind: .completed, toStatus: .completed) {} else {
            XCTFail("진행 상태에서 체크리스트 completed는 실패해야 한다")
        }
        if case .failure = StatusRules.apply(scopeType: .checklistItem, from: .planned,
                                             kind: .completed, toStatus: .planned) {} else {
            XCTFail("toStatus 불일치는 실패해야 한다")
        }
    }

    private func isFailure<T, E>(_ result: Result<T, E>) -> Bool {
        if case .failure = result { return true }
        return false
    }

    // MARK: - PlanNormalizer

    func testPlanNormalizerMergesWholeTaskAndDeduplicatesLabels() {
        let items: [WeekPlanItem] = [
            WeekPlanItem(id: "p1", weekPlanId: "w", taskId: "A", scopeType: .wholeTask,
                         label: "A 전체", state: .confirmed),
            WeekPlanItem(id: "p2", weekPlanId: "w", taskId: "A", scopeType: .checklistItem,
                         scopeId: "c1", label: "세부 1", state: .confirmed),
            WeekPlanItem(id: "p3", weekPlanId: "w", taskId: "A", scopeType: .checklistItem,
                         scopeId: "c1", label: "세부 1", state: .confirmed),
            WeekPlanItem(id: "p4", weekPlanId: "w", taskId: "A", scopeType: .checklistItem,
                         scopeId: "c2", label: nil, state: .confirmed),
            WeekPlanItem(id: "p5", weekPlanId: "w", taskId: "A", scopeType: .wholeTask,
                         label: "A 전체", state: .confirmed),
            WeekPlanItem(id: "p6", weekPlanId: "w", taskId: "A", scopeType: .wholeTask,
                         label: "두 번째", state: .confirmed),
            WeekPlanItem(id: "p7", weekPlanId: "w", taskId: "B", scopeType: .wholeTask,
                         label: "후보", state: .candidate),
            WeekPlanItem(id: "p8", weekPlanId: "w", taskId: "A", scopeType: .checklistItem,
                         scopeId: "c1", label: "제외", state: .excluded),
        ]
        let plan = PlanNormalizer.normalize(items)
        XCTAssertEqual(plan, [
            FactPlanItem(planItemIds: ["p1", "p2", "p3", "p4", "p5", "p6"],
                         taskId: "A", scopeType: .wholeTask, scopeId: nil,
                         labels: ["A 전체", "세부 1", "두 번째"]),
        ])
    }

    func testPlanNormalizerGroupsByScopePreservesOrderAndWhitespaceLabels() {
        let items: [WeekPlanItem] = [
            WeekPlanItem(id: "b1", weekPlanId: "w", taskId: "B", scopeType: .taskProject,
                         scopeId: "B/p1", label: "프로젝트 B", state: .confirmed),
            WeekPlanItem(id: "b2", weekPlanId: "w", taskId: "B", scopeType: .taskProject,
                         scopeId: "B/p1", label: "   ", state: .confirmed),
            WeekPlanItem(id: "b3", weekPlanId: "w", taskId: "B", scopeType: .taskProject,
                         scopeId: "B/p2", label: "프로젝트 B", state: .confirmed),
            WeekPlanItem(id: "b4", weekPlanId: "w", taskId: "B", scopeType: .checklistItem,
                         scopeId: "x", label: "체크", state: .confirmed),
            WeekPlanItem(id: "b5", weekPlanId: "w", taskId: "B", scopeType: .checklistItem,
                         scopeId: "x", label: "체크", state: .confirmed),
            WeekPlanItem(id: "a1", weekPlanId: "w", taskId: "A", scopeType: .checklistItem,
                         scopeId: "y", label: nil, state: .confirmed),
            WeekPlanItem(id: "a2", weekPlanId: "w", taskId: "A", scopeType: .checklistItem,
                         scopeId: "y", label: "새 체크", state: .confirmed),
        ]
        let plan = PlanNormalizer.normalize(items)
        XCTAssertEqual(plan.map(\.taskId), ["B", "B", "B", "A"])
        XCTAssertEqual(plan.map(\.planItemIds), [["b1", "b2"], ["b3"], ["b4", "b5"], ["a1", "a2"]])
        XCTAssertEqual(plan.map(\.scopeId), ["B/p1", "B/p2", "x", "y"])
        XCTAssertEqual(plan.map(\.labels), [["프로젝트 B", "   "], ["프로젝트 B"], ["체크"], ["새 체크"]])
        XCTAssertTrue(PlanNormalizer.normalize([]).isEmpty)
    }

    // MARK: - LinkExtractor

    func testLinkExtractorHandlesMarkdownParenthesesQueryAndDuplicates() {
        let jira = "https://jira.example.test/browse/PAY-12?tab=comments&sort=asc#top"
        let wiki = "https://wiki.example.test/A_(B)"
        let text = "[이슈](https://jira.example.test/browse/PAY-12?tab=comments&sort=asc#top) "
            + "참고 (\(wiki)). 다시 <https://wiki.example.test/A_(B)> "
            + "중복 https://jira.example.test/browse/PAY-12?tab=comments&sort=asc#top, 끝"
        XCTAssertEqual(LinkExtractor.urls(in: text), [jira, wiki])
        XCTAssertEqual(LinkExtractor.urls(in: "HTTP://Example.test/Path?A=1"), ["HTTP://Example.test/Path?A=1"])
        XCTAssertEqual(LinkExtractor.urls(in: "[링크](https://example.test/a_(b)) https://example.test/a_(b)."),
                       ["https://example.test/a_(b)"])
        XCTAssertEqual(LinkExtractor.urls(in: "경로 https://example.test/문서/검토?q=한글"),
                       ["https://example.test/문서/검토?q=한글"])
    }

    func testLinkExtractorIgnoresMalformedAndNonHTTPURLs() {
        XCTAssertTrue(LinkExtractor.urls(in: "").isEmpty)
        XCTAssertTrue(LinkExtractor.urls(in: "URL 없음").isEmpty)
        XCTAssertTrue(LinkExtractor.urls(in: "ftp://example.test/file, mailto:a@example.test").isEmpty)
        XCTAssertTrue(LinkExtractor.urls(in: "https:// http://").isEmpty)
        XCTAssertEqual(LinkExtractor.urls(in: "https://example.test/a. (다음 문장)"), ["https://example.test/a"])
        XCTAssertEqual(LinkExtractor.urls(in: "\"https://example.test/q?x=1\"!"), ["https://example.test/q?x=1"])
    }

    // MARK: - LineDiff

    func testLineDiffIdenticalMultiline() {
        let text = "첫 줄\n둘째 줄\n셋째 줄"
        let diff = LineDiff.diff(old: text, new: text)
        XCTAssertEqual(diff, [
            DiffLine(kind: .same, text: "첫 줄"),
            DiffLine(kind: .same, text: "둘째 줄"),
            DiffLine(kind: .same, text: "셋째 줄"),
        ])
    }

    func testLineDiffMultilineInsertionAndDeletion() {
        let inserted = LineDiff.diff(old: "a\nb\nd", new: "a\nb\nc\nd")
        XCTAssertEqual(inserted, [
            DiffLine(kind: .same, text: "a"),
            DiffLine(kind: .same, text: "b"),
            DiffLine(kind: .added, text: "c"),
            DiffLine(kind: .same, text: "d"),
        ])
        let deleted = LineDiff.diff(old: "a\nb\nc\nd", new: "a\nd")
        XCTAssertEqual(deleted, [
            DiffLine(kind: .same, text: "a"),
            DiffLine(kind: .removed, text: "b"),
            DiffLine(kind: .removed, text: "c"),
            DiffLine(kind: .same, text: "d"),
        ])
        let append = LineDiff.diff(old: "a\nb", new: "a\nb\nc\nd")
        XCTAssertEqual(append, [
            DiffLine(kind: .same, text: "a"),
            DiffLine(kind: .same, text: "b"),
            DiffLine(kind: .added, text: "c"),
            DiffLine(kind: .added, text: "d"),
        ])
    }

    func testLineDiffMultilineReplacementAndTrailingNewline() {
        let replaced = LineDiff.diff(old: "제목\nold1\nold2\n끝", new: "제목\nnew1\nnew2\n끝")
        XCTAssertEqual(replaced, [
            DiffLine(kind: .same, text: "제목"),
            DiffLine(kind: .removed, text: "old1"),
            DiffLine(kind: .removed, text: "old2"),
            DiffLine(kind: .added, text: "new1"),
            DiffLine(kind: .added, text: "new2"),
            DiffLine(kind: .same, text: "끝"),
        ])
        // 마지막 개행도 한 줄(빈 줄)로 유지한다.
        XCTAssertEqual(LineDiff.diff(old: "a\n", new: "a\n"), [
            DiffLine(kind: .same, text: "a"),
            DiffLine(kind: .same, text: ""),
        ])
        XCTAssertEqual(LineDiff.diff(old: "a\n", new: "a"), [
            DiffLine(kind: .same, text: "a"),
            DiffLine(kind: .removed, text: ""),
        ])
    }
}
