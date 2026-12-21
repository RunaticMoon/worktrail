import Foundation
import Observation

/// 날짜 화면 상단 상태 요약. 결정적 집계만 담고 AI·Secret을 쓰지 않는다.
public struct DayStatusSummary: Equatable, Sendable {
    public var completedOnDayCount: Int
    public var inProgressCount: Int
    public var plannedCount: Int
    public var overdueCount: Int
    public var heldCount: Int
    public var cancelledCount: Int
    public var inProgressWithoutActivityCount: Int
    public var dailyReportState: ReportVersionState?

    public init(completedOnDayCount: Int, inProgressCount: Int, plannedCount: Int,
                overdueCount: Int, heldCount: Int, cancelledCount: Int,
                inProgressWithoutActivityCount: Int, dailyReportState: ReportVersionState?) {
        self.completedOnDayCount = completedOnDayCount
        self.inProgressCount = inProgressCount
        self.plannedCount = plannedCount
        self.overdueCount = overdueCount
        self.heldCount = heldCount
        self.cancelledCount = cancelledCount
        self.inProgressWithoutActivityCount = inProgressWithoutActivityCount
        self.dailyReportState = dailyReportState
    }
}

/// 날짜 화면의 주간 누적 요약. 결정적 집계만 담고 AI·Secret을 쓰지 않는다.
public struct DayWeekSummary: Equatable, Sendable {
    public var weekStart: WorkDate
    public var isCurrentWeek: Bool
    public var completedTaskCount: Int
    public var activityCount: Int
    public var memoCount: Int
    public var weeklyReportState: ReportVersionState?

    public init(weekStart: WorkDate, isCurrentWeek: Bool = true, completedTaskCount: Int, activityCount: Int,
                memoCount: Int, weeklyReportState: ReportVersionState?) {
        self.weekStart = weekStart
        self.isCurrentWeek = isCurrentWeek
        self.completedTaskCount = completedTaskCount
        self.activityCount = activityCount
        self.memoCount = memoCount
        self.weeklyReportState = weeklyReportState
    }
}

@Observable @MainActor public final class DayViewModel {
    public var selectedDate: WorkDate
    public var includeHeldAndCancelled = false
    public private(set) var box: DayBox?
    /// Existing daily AI output only. Loading the day never generates a report or invokes AI.
    public private(set) var aiSummary: ReportVersion?
    /// Deterministic daily status counts for `selectedDate`.
    public private(set) var summary: DayStatusSummary?
    /// Deterministic weekly cumulative summary for the week containing `selectedDate`.
    public private(set) var weekSummary: DayWeekSummary?
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    @ObservationIgnored private let environment: AppEnvironment

    public init(environment: AppEnvironment) {
        self.environment = environment
        selectedDate = environment.calendar.workDate(of: environment.options.clock.now())
    }
    public func load() {
        isLoading = true
        defer { isLoading = false }
        do {
            let fullBox = try environment.dayBox.dayBox(for: selectedDate, includeHeldAndCancelled: true)
            if includeHeldAndCancelled {
                box = fullBox
            } else {
                box = DayBox(date: fullBox.date, isToday: fullBox.isToday, isPast: fullBox.isPast,
                             timeline: fullBox.timeline,
                             tasks: fullBox.tasks.filter { $0.status != .onHold && $0.status != .cancelled },
                             memos: fullBox.memos, sourceActivities: fullBox.sourceActivities)
            }
            aiSummary = nil
            let dailyReport = try environment.repo.report(family: .performance, periodType: .daily,
                periodKey: environment.periods.periodKey(.daily, containing: selectedDate))
            var dailyReportState: ReportVersionState?
            if let dailyReport {
                let versions = try environment.repo.reportVersions(reportId: dailyReport.id)
                aiSummary = versions.filter { $0.generator != "deterministic" }.max { $0.version < $1.version }
                dailyReportState = Self.activeReportState(in: versions)
            }
            summary = Self.makeStatusSummary(fullBox.tasks, selectedDate: selectedDate,
                                             dailyReportState: dailyReportState)
            weekSummary = try makeWeekSummary()
            errorMessage = nil
        } catch {
            box = nil; aiSummary = nil; summary = nil; weekSummary = nil
            errorMessage = "하루 기록을 불러오지 못했습니다. 다시 시도하세요."
        }
    }
    public func move(days: Int) {
        selectedDate = environment.calendar.adding(days: days, to: selectedDate)
        load()
    }
    public func showToday() {
        selectedDate = environment.calendar.workDate(of: environment.options.clock.now())
        load()
    }

    // MARK: - 결정적 요약

    private static func makeStatusSummary(_ rows: [DayTaskRow], selectedDate: WorkDate,
                                          dailyReportState: ReportVersionState?) -> DayStatusSummary {
        DayStatusSummary(
            completedOnDayCount: rows.filter { $0.completedOnDay }.count,
            inProgressCount: rows.filter { $0.status == .inProgress }.count,
            plannedCount: rows.filter { $0.status == .planned }.count,
            overdueCount: rows.filter {
                guard let dueOn = $0.dueOn else { return false }
                return dueOn < selectedDate && $0.status != .completed && $0.status != .cancelled
            }.count,
            heldCount: rows.filter { $0.status == .onHold }.count,
            cancelledCount: rows.filter { $0.status == .cancelled }.count,
            inProgressWithoutActivityCount: rows.filter {
                $0.status == .inProgress && !$0.hasActivityOnDay && !$0.startedOnDay
            }.count,
            dailyReportState: dailyReportState)
    }

    private static func activeReportState(in versions: [ReportVersion]) -> ReportVersionState? {
        let active = versions.filter { $0.state != .superseded }.max { $0.version < $1.version }
        return (active ?? versions.max { $0.version < $1.version })?.state
    }

    private func makeWeekSummary() throws -> DayWeekSummary {
        let today = environment.calendar.workDate(of: environment.options.clock.now())
        let weekStart = environment.periods.weekStart(containing: selectedDate)
        let isCurrentWeek = weekStart == environment.periods.weekStart(containing: today)
        let weekRange = environment.periods.range(.weekly, containing: selectedDate)
        let taskIds = Set(try environment.repo.tasks().map(\.id))
        let effective = StateReplay.effectiveEvents(try environment.repo.allEvents(), knownAt: nil)
        let completedTaskIds = Set(effective.compactMap { event -> String? in
            guard taskIds.contains(event.taskId), event.scopeType == .task,
                  weekRange.contains(event.effectiveDate) else { return nil }
            let completed = event.kind == .completed
                || (event.kind == .created && event.toStatus == .completed)
            return completed ? event.taskId : nil
        })
        let activityCount = try environment.repo.activities(in: weekRange).count
        let memoCount = try environment.repo.memos(in: weekRange).count
        var weeklyReportState: ReportVersionState?
        if let report = try environment.repo.report(family: .submission, periodType: .weekly,
                                                    periodKey: weekStart.iso) {
            let versions = try environment.repo.reportVersions(reportId: report.id)
            weeklyReportState = Self.activeReportState(in: versions)
        }
        return DayWeekSummary(weekStart: weekStart, isCurrentWeek: isCurrentWeek,
                              completedTaskCount: completedTaskIds.count,
                              activityCount: activityCount, memoCount: memoCount,
                              weeklyReportState: weeklyReportState)
    }
}
