import XCTest
@testable import WorkLogCore

private actor EdgeCallCounter {
    private var counts: [String: Int] = [:]
    func next(_ key: String) -> Int {
        let value = counts[key, default: 0] + 1
        counts[key] = value
        return value
    }
    func total() -> Int { counts.values.reduce(0, +) }
}

private actor EdgeDueJobRecorder {
    private var jobs: [DueJob] = []
    private var counts: [String: Int] = [:]
    func record(_ job: DueJob) {
        jobs.append(job)
        counts[SchedulePlanner.key(for: job.type, periodKey: job.periodKey), default: 0] += 1
    }
    func allJobs() -> [DueJob] { jobs }
    func count(forKey key: String) -> Int {
        counts[key, default: 0]
    }
    func total() -> Int { jobs.count }
}

private struct EdgeFailure: Error {}

final class SchedulerPlannerEdgeTests: XCTestCase {
    private let calendar = WorkCalendar()
    private let periods = Periods()

    private func kst(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        var c = DateComponents()
        c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi; c.second = s
        return cal.date(from: c)!
    }

    private func day(_ iso: String) -> WorkDate { WorkDate(iso)! }

    private func makeRunner(clock: FixedClock, since: WorkDate,
                            settings: AppSettings = AppSettings()) throws -> (SchedulerRunner, WorkRepository) {
        let repo = try WorkRepository.inMemory(clock: clock, ids: SequentialIDGenerator(), calendar: calendar)
        let runner = SchedulerRunner(repo: repo, periods: periods, clock: clock,
                                     settings: settings, since: since)
        return (runner, repo)
    }

    // MARK: - 주간/월간 보고 예약 경계 (KST 자정·주말·연말)

    func testWeeklyMonthlyAndYearEndPlanningBoundariesInKST() {
        // 일요일 23:59:59에는 아직 그 주 성과가 열리지 않는다.
        let weeklyBefore = SchedulePlanner.dueJobs(now: kst(2027, 1, 3, 23, 59, 59),
                                                   since: day("2026-12-28"), existingKeys: [],
                                                   settings: AppSettings(), periods: periods)
        XCTAssertFalse(weeklyBefore.contains { $0.type == .weeklyPerformance })
        XCTAssertTrue(weeklyBefore.contains { $0.type == .dailyClose && $0.periodKey == "2027-01-02" })
        XCTAssertFalse(weeklyBefore.contains { $0.type == .dailyClose && $0.periodKey == "2027-01-03" })

        // 월요일 00:00:00 정확히 지난주(연말 걸친 ISO 주) 성과가 열린다.
        let weeklyAt = SchedulePlanner.dueJobs(now: kst(2027, 1, 4, 0, 0, 0),
                                               since: day("2026-12-28"), existingKeys: [],
                                               settings: AppSettings(), periods: periods)
        let weekly = weeklyAt.filter { $0.type == .weeklyPerformance }
        XCTAssertEqual(weekly.map(\.periodKey), ["2026-W53"])
        XCTAssertEqual(weekly.first?.range,
                       DateRange(start: day("2026-12-28"), endExclusive: day("2027-01-04")))
        XCTAssertEqual(weekly.first?.scheduledFor, kst(2027, 1, 4, 0, 0, 0))
        XCTAssertTrue(weeklyAt.contains { $0.type == .dailyClose && $0.periodKey == "2027-01-03" })
        XCTAssertFalse(weeklyAt.contains {
            $0.type == .mondayReview && $0.scheduledFor == kst(2027, 1, 4, 9, 0, 0)
        }, "월요일 09:00 전에는 이번 주 검토 알림이 아니다")

        // 연말 23:59:59 → 새해 00:00:00에 12월 월간·4분기 성과가 열린다.
        let yearEndBefore = SchedulePlanner.dueJobs(now: kst(2026, 12, 31, 23, 59, 59),
                                                    since: day("2026-12-31"), existingKeys: [],
                                                    settings: AppSettings(), periods: periods)
        XCTAssertFalse(yearEndBefore.contains {
            $0.type == .monthlyPerformance || $0.type == .quarterlyPerformance
        })
        let yearEndAt = SchedulePlanner.dueJobs(now: kst(2027, 1, 1, 0, 0, 0),
                                                since: day("2026-12-31"), existingKeys: [],
                                                settings: AppSettings(), periods: periods)
        let monthly = yearEndAt.filter { $0.type == .monthlyPerformance }
        XCTAssertEqual(monthly.map(\.periodKey), ["2026-12"])
        XCTAssertEqual(monthly.first?.range,
                       DateRange(start: day("2026-12-01"), endExclusive: day("2027-01-01")))
        XCTAssertEqual(monthly.first?.scheduledFor, kst(2027, 1, 1, 0, 0, 0))
        let quarterly = yearEndAt.filter { $0.type == .quarterlyPerformance }
        XCTAssertEqual(quarterly.map(\.periodKey), ["2026-Q4"])
        XCTAssertEqual(quarterly.first?.range,
                       DateRange(start: day("2026-10-01"), endExclusive: day("2027-01-01")))
        XCTAssertTrue(yearEndAt.contains { $0.type == .dailyClose && $0.periodKey == "2026-12-31" })
        XCTAssertFalse(yearEndAt.contains { $0.type == .monthlyPerformance && $0.periodKey == "2027-01" })
    }

    func testMondayReviewCustomTimeBoundaryAndSundayGap() {
        var settings = AppSettings()
        settings.mondayReminderTime = "10:30"
        let sunday = SchedulePlanner.dueJobs(now: kst(2027, 1, 3, 23, 59, 59), since: day("2027-01-03"),
                                             existingKeys: [], settings: settings, periods: periods)
        XCTAssertFalse(sunday.contains { $0.type == .mondayReview })
        let before = SchedulePlanner.dueJobs(now: kst(2027, 1, 4, 10, 29, 59), since: day("2027-01-03"),
                                             existingKeys: [], settings: settings, periods: periods)
        XCTAssertFalse(before.contains { $0.type == .mondayReview })
        let at = SchedulePlanner.dueJobs(now: kst(2027, 1, 4, 10, 30, 0), since: day("2027-01-03"),
                                         existingKeys: [], settings: settings, periods: periods)
        let review = at.first { $0.type == .mondayReview }
        XCTAssertEqual(review?.periodKey, "2027-W01")
        XCTAssertEqual(review?.range, DateRange(start: day("2026-12-28"), endExclusive: day("2027-01-04")))
        XCTAssertEqual(review?.scheduledFor, kst(2027, 1, 4, 10, 30, 0))
    }

    func testRunnerUsesInjectedClockAcrossMidnightBoundary() async throws {
        let clock = FixedClock(kst(2027, 1, 3, 23, 59, 59))
        let (runner, _) = try makeRunner(clock: clock, since: day("2027-01-03"))
        let recorder = EdgeDueJobRecorder()

        let beforeMidnight = try await runner.runDue { job in await recorder.record(job) }
        XCTAssertTrue(beforeMidnight.isEmpty)
        let earlyRecorded = await recorder.total()
        XCTAssertEqual(earlyRecorded, 0)

        clock.set(kst(2027, 1, 4, 0, 0, 0))
        let processed = try await runner.runDue { job in await recorder.record(job) }
        let weekly = try XCTUnwrap(processed.first { $0.type == .weeklyPerformance && $0.periodKey == "2026-W53" })
        XCTAssertEqual(weekly.scheduledFor, kst(2027, 1, 4, 0, 0, 0))
        XCTAssertEqual(weekly.state, .succeeded)
        XCTAssertFalse(weekly.recoveredLate, "정확한 예약 시각 실행은 늦은 복구가 아니다")
        let daily = try XCTUnwrap(processed.first { $0.type == .dailyClose && $0.periodKey == "2027-01-03" })
        XCTAssertEqual(daily.scheduledFor, kst(2027, 1, 4, 0, 0, 0))
        XCTAssertFalse(daily.recoveredLate)
        XCTAssertFalse(processed.contains { $0.type == .mondayReview })

        let recorded = await recorder.allJobs()
        XCTAssertEqual(recorded.count, processed.count)
        XCTAssertEqual(recorded.first { $0.type == .weeklyPerformance }?.range,
                       DateRange(start: day("2026-12-28"), endExclusive: day("2027-01-04")))
    }

    // MARK: - TaskReminderPlanner 경계

    func testTaskReminderExactNineAMAndPastDueAtKSTBoundary() {
        let dueToday = WorkTask(id: "edge-due-today", title: "마감 당일", dueOn: day("2026-11-02"),
                                createdAt: kst(2026, 11, 1, 12), cachedStatus: .planned,
                                dueReminderDaysBefore: 0)
        let before = TaskReminderPlanner.reminders(tasks: [dueToday], now: kst(2026, 11, 2, 8, 59, 59),
                                                   calendar: calendar)
        XCTAssertEqual(before.map(\.id), ["worklog.task-due.edge-due-today.2026-11-02"])
        XCTAssertEqual(before.first?.scheduledFor, kst(2026, 11, 2, 9, 0, 0))
        XCTAssertTrue(TaskReminderPlanner.reminders(tasks: [dueToday], now: kst(2026, 11, 2, 9, 0, 0),
                                                    calendar: calendar).isEmpty)

        // 자정 직후: 어제 마감한 업무는 지난 마감으로 제외된다.
        let pastDue = WorkTask(id: "edge-past", title: "지난 마감", dueOn: day("2026-11-01"),
                               createdAt: kst(2026, 10, 30, 12), cachedStatus: .inProgress,
                               dueReminderDaysBefore: 3)
        XCTAssertTrue(TaskReminderPlanner.reminders(tasks: [pastDue], now: kst(2026, 11, 2, 0, 0, 0),
                                                    calendar: calendar).isEmpty)
    }

    func testTaskReminderRepeatedCallsAreStableAndTerminalTasksExcluded() {
        let clock = FixedClock(kst(2026, 12, 29, 8, 0, 0))
        let tasks = [
            WorkTask(id: "t1", title: "연말 마감 임박", dueOn: day("2026-12-31"),
                     createdAt: kst(2026, 12, 28, 12), dueReminderDaysBefore: 2),
            WorkTask(id: "t2", title: "연말 마감 하루 전", dueOn: day("2026-12-31"),
                     createdAt: kst(2026, 12, 28, 12), dueReminderDaysBefore: 1),
            WorkTask(id: "done", title: "완료 업무", dueOn: day("2026-12-31"),
                     createdAt: kst(2026, 12, 28, 12), cachedStatus: .completed, dueReminderDaysBefore: 3),
            WorkTask(id: "cancel", title: "취소 업무", dueOn: day("2026-12-31"),
                     createdAt: kst(2026, 12, 28, 12), cachedStatus: .cancelled, dueReminderDaysBefore: 3),
        ]
        var deleted = WorkTask(id: "deleted", title: "삭제 업무", dueOn: day("2026-12-31"),
                               createdAt: kst(2026, 12, 28, 12), dueReminderDaysBefore: 3)
        deleted.deletedAt = kst(2026, 12, 28, 13)
        let all = tasks + [deleted]
        func planned() -> [TaskDueReminder] {
            TaskReminderPlanner.reminders(tasks: all, now: clock.now(), calendar: calendar)
        }

        let first = planned()
        XCTAssertEqual(Set(first.map(\.id)).count, first.count)
        XCTAssertEqual(Set(first.map(\.taskID)), ["t1", "t2"])
        XCTAssertEqual(first.filter { $0.taskID == "t1" }.map(\.reminderDate),
                       ["2026-12-29", "2026-12-30", "2026-12-31"].map(day))
        XCTAssertEqual(first.filter { $0.taskID == "t2" }.map(\.reminderDate),
                       ["2026-12-30", "2026-12-31"].map(day))

        XCTAssertEqual(planned(), first, "같은 시각 재호출은 같은 알림 목록이어야 한다")
        clock.advance(by: 30 * 60)
        XCTAssertEqual(planned(), first)

        clock.advance(by: 30 * 60) // 09:00:00 정확히: 당일 09:00 알림은 이미 지난 시각이 된다.
        let afterNine = planned()
        XCTAssertEqual(afterNine.count, 4)
        XCTAssertFalse(afterNine.contains { $0.reminderDate == day("2026-12-29") })
        for reminder in afterNine {
            XCTAssertTrue(first.contains { $0.id == reminder.id && $0.scheduledFor == reminder.scheduledFor })
        }

        clock.set(kst(2027, 1, 1, 0, 0, 0))
        XCTAssertTrue(planned().isEmpty, "마감이 지난 업무는 재생하지 않는다")
    }

    // MARK: - SchedulerRunner 경계

    func testRunnerRecoversYearEndMissedPeriodsOnceAndRejectsRerun() async throws {
        let clock = FixedClock(kst(2027, 1, 4, 0, 0, 0))
        let (runner, repo) = try makeRunner(clock: clock, since: day("2026-12-31"))
        let recorder = EdgeDueJobRecorder()

        let processed = try await runner.runDue { job in await recorder.record(job) }
        XCTAssertEqual(processed.count, 7)
        XCTAssertEqual(Set(processed.map { SchedulePlanner.key(for: $0.type, periodKey: $0.periodKey) }).count,
                       processed.count)
        for job in processed {
            XCTAssertEqual(job.state, .succeeded)
            let calls = await recorder.count(forKey: SchedulePlanner.key(for: job.type, periodKey: job.periodKey))
            XCTAssertEqual(calls, 1)
        }
        let weekly = try XCTUnwrap(processed.first { $0.type == .weeklyPerformance })
        XCTAssertEqual(weekly.periodKey, "2026-W53")
        XCTAssertFalse(weekly.recoveredLate)
        let monthly = try XCTUnwrap(processed.first { $0.type == .monthlyPerformance })
        XCTAssertEqual(monthly.periodKey, "2026-12")
        XCTAssertEqual(monthly.scheduledFor, kst(2027, 1, 1, 0, 0, 0))
        let quarterly = try XCTUnwrap(processed.first { $0.type == .quarterlyPerformance })
        XCTAssertEqual(quarterly.periodKey, "2026-Q4")
        let daily = try XCTUnwrap(processed.first { $0.type == .dailyClose && $0.periodKey == "2026-12-31" })
        XCTAssertTrue(daily.recoveredLate)

        let recorded = await recorder.allJobs()
        let recordedWeekly = try XCTUnwrap(recorded.first { $0.type == .weeklyPerformance })
        XCTAssertEqual(recordedWeekly.range,
                       DateRange(start: day("2026-12-28"), endExclusive: day("2027-01-04")))
        let recordedMonthly = try XCTUnwrap(recorded.first { $0.type == .monthlyPerformance })
        XCTAssertEqual(recordedMonthly.range,
                       DateRange(start: day("2026-12-01"), endExclusive: day("2027-01-01")))
        let recordedQuarterly = try XCTUnwrap(recorded.first { $0.type == .quarterlyPerformance })
        XCTAssertEqual(recordedQuarterly.range,
                       DateRange(start: day("2026-10-01"), endExclusive: day("2027-01-01")))

        // 같은 실행기와 더 늦은 since의 실행기 모두 이미 성공한 기간을 다시 실행하지 않는다.
        let rerun = try await runner.runDue { job in await recorder.record(job) }
        XCTAssertTrue(rerun.isEmpty)
        let overlapping = SchedulerRunner(repo: repo, periods: periods, clock: clock,
                                          settings: AppSettings(), since: day("2027-01-01"))
        let overlapRun = try await overlapping.runDue { job in await recorder.record(job) }
        XCTAssertTrue(overlapRun.isEmpty)

        let finalCalls = await recorder.total()
        XCTAssertEqual(finalCalls, 7)
        let rows = try repo.scheduledJobs()
        XCTAssertEqual(rows.count, 7)
        XCTAssertEqual(try repo.scheduledJobKeys().count, 7)
        XCTAssertEqual(try repo.scheduledJobs(states: [.succeeded]).count, 7)
    }

    func testRunnerFailureBackoffBoundaryAndRetrySuccess() async throws {
        let clock = FixedClock(kst(2026, 11, 4, 10, 0, 0))
        let (runner, repo) = try makeRunner(clock: clock, since: day("2026-11-03"))
        let counter = EdgeCallCounter()
        let handler: (DueJob) async throws -> Void = { job in
            let attempt = await counter.next(SchedulePlanner.key(for: job.type, periodKey: job.periodKey))
            if attempt == 1 { throw EdgeFailure() }
        }

        let first = try await runner.runDue(maxAttempts: 2, handler: handler)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.state, .failed)
        XCTAssertEqual(first.first?.attempts, 1)
        XCTAssertNotNil(first.first?.lastError)
        XCTAssertEqual(first.first?.lastAttemptAt, Optional(clock.now()))
        XCTAssertEqual(first.first?.recoveredLate, true)
        let failed = try XCTUnwrap(try repo.scheduledJob(type: .dailyClose, periodKey: "2026-11-03"))
        XCTAssertEqual(failed.state, .failed)

        clock.advance(by: 3599)
        let tooEarly = try await runner.runDue(maxAttempts: 2, handler: handler)
        XCTAssertTrue(tooEarly.isEmpty)
        let callsBeforeBackoff = await counter.total()
        XCTAssertEqual(callsBeforeBackoff, 1)

        clock.advance(by: 1) // 정확히 3600초 뒤 재시도한다.
        let second = try await runner.runDue(maxAttempts: 2, handler: handler)
        let retried = try XCTUnwrap(second.first)
        XCTAssertEqual(retried.state, .succeeded)
        XCTAssertEqual(retried.attempts, 2)
        XCTAssertNil(retried.lastError)
        XCTAssertEqual(retried.recoveredLate, true)
        let callsAfterRetry = await counter.total()
        XCTAssertEqual(callsAfterRetry, 2)

        clock.advance(by: 7200)
        let noRepeat = try await runner.runDue(maxAttempts: 5, handler: handler)
        XCTAssertTrue(noRepeat.isEmpty)
        let callsFinal = await counter.total()
        XCTAssertEqual(callsFinal, 2)
    }

    func testRunnerCancellationKeepsPendingAndMaxAttemptsBoundary() async throws {
        let clock = FixedClock(kst(2026, 11, 4, 10, 0, 0))
        let (runner, repo) = try makeRunner(clock: clock, since: day("2026-11-03"))
        let counter = EdgeCallCounter()
        let cancelling: (DueJob) async throws -> Void = { job in
            _ = await counter.next(SchedulePlanner.key(for: job.type, periodKey: job.periodKey))
            throw CancellationError()
        }
        do {
            _ = try await runner.runDue(maxAttempts: 2, handler: cancelling)
            XCTFail("CancellationError must propagate")
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        let pending = try XCTUnwrap(try repo.scheduledJob(type: .dailyClose, periodKey: "2026-11-03"))
        XCTAssertEqual(pending.state, .pending)
        XCTAssertEqual(pending.attempts, 0)
        XCTAssertNil(pending.lastError)

        let retry = try await runner.runDue(maxAttempts: 2) { job in
            _ = await counter.next(SchedulePlanner.key(for: job.type, periodKey: job.periodKey))
        }
        XCTAssertEqual(retry.first?.state, .succeeded)
        XCTAssertEqual(retry.first?.attempts, 1)

        // maxAttempts=0이면 계획만 하고 실행하지 않으며, maxAttempts=1 실패는 한 번만 시도한다.
        let boundedClock = FixedClock(kst(2026, 11, 4, 10, 0, 0))
        let (boundedRunner, boundedRepo) = try makeRunner(clock: boundedClock, since: day("2026-11-03"))
        let boundedCounter = EdgeCallCounter()
        let failing: (DueJob) async throws -> Void = { job in
            _ = await boundedCounter.next(SchedulePlanner.key(for: job.type, periodKey: job.periodKey))
            throw EdgeFailure()
        }
        let none = try await boundedRunner.runDue(maxAttempts: 0, handler: failing)
        XCTAssertTrue(none.isEmpty)
        let planned = try XCTUnwrap(try boundedRepo.scheduledJob(type: .dailyClose, periodKey: "2026-11-03"))
        XCTAssertEqual(planned.state, .pending)
        XCTAssertEqual(planned.attempts, 0)

        let once = try await boundedRunner.runDue(maxAttempts: 1, handler: failing)
        XCTAssertEqual(once.first?.state, .failed)
        XCTAssertEqual(once.first?.attempts, 1)
        boundedClock.advance(by: 3600)
        let noMore = try await boundedRunner.runDue(maxAttempts: 1, handler: failing)
        XCTAssertTrue(noMore.isEmpty)
        let boundedCalls = await boundedCounter.total()
        XCTAssertEqual(boundedCalls, 1)
    }
}
