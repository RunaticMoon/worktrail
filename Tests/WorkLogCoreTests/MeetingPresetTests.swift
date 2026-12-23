import XCTest
@testable import WorkLogCore

final class MeetingPresetTests: XCTestCase {
    private let calendar = WorkCalendar()
    private func at(_ date: String, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.startOfDay(WorkDate(date)!).addingTimeInterval(Double(hour * 3600 + minute * 60))
    }
    private func repo(_ now: Date) throws -> WorkRepository {
        try .inMemory(clock: FixedClock(now), ids: SequentialIDGenerator(prefix: "preset"))
    }

    func testPresetRoundTripEditAndDeleteKeepsCreatedMeetings() throws {
        let repo = try repo(at("2026-12-23", 10)), service = MeetingPresetService(repo: repo)
        let project = try repo.findOrCreateProject(name: "플랫폼")
        let content = MeetingPresetContent(projectIDs: [project.id], participants: ["가"], agenda: "안건", notes: "결정:",
                                           application: .init(bundleID: "a.b", name: "회의 앱"))
        let saved = try service.save(name: "  주간 회의 ", content: content, schedule: .init(weekdays: [3, 1, 3], startMinute: 600))
        XCTAssertEqual(saved.name, "주간 회의")
        XCTAssertEqual(saved.schedule?.weekdays, [1, 3])
        XCTAssertEqual(try service.presets(), [saved])

        let meeting = try service.createMeeting(presetID: saved.id)
        XCTAssertEqual(meeting.title, "주간 회의")
        XCTAssertEqual(meeting.workDate, WorkDate("2026-12-23"))
        XCTAssertEqual(meeting.notes, "결정:")
        XCTAssertTrue(meeting.localOnly)
        XCTAssertEqual(meeting.metadata?.projectIDs, [project.id])
        XCTAssertEqual(meeting.metadata?.agenda, "안건")
        XCTAssertNotNil(try service.preset(id: saved.id)?.lastStartedAt)

        let edited = try service.save(id: saved.id, name: "이름 변경", content: .init())
        XCTAssertNil(edited.schedule)
        XCTAssertNotNil(edited.lastStartedAt)
        try service.delete(id: saved.id)
        XCTAssertTrue(try service.presets().isEmpty)
        XCTAssertEqual(try MeetingService(repo: repo).meeting(id: meeting.id)?.title, "주간 회의")
    }

    func testMissingProjectAndTagDoNotBlockStart() throws {
        let repo = try repo(at("2026-12-23", 10)), service = MeetingPresetService(repo: repo)
        let saved = try service.save(name: "회의", content: .init(projectIDs: ["gone"], tagIDs: ["gone"]))
        let meeting = try service.createMeeting(presetID: saved.id)
        XCTAssertEqual(meeting.metadata?.projectIDs, [])
        XCTAssertEqual(meeting.metadata?.tagIDs, [])
    }

    func testInvalidInputIsRejected() throws {
        let service = MeetingPresetService(repo: try repo(at("2026-12-23", 10)))
        XCTAssertThrowsError(try service.save(name: " ", content: .init()))
        XCTAssertThrowsError(try service.save(name: "a", content: .init(), schedule: .init(weekdays: [], startMinute: 0)))
        XCTAssertThrowsError(try service.save(name: "a", content: .init(), schedule: .init(weekdays: [8], startMinute: 0)))
        XCTAssertThrowsError(try service.save(id: "none", name: "a", content: .init()))
        XCTAssertThrowsError(try service.createMeeting(presetID: "none"))
        XCTAssertTrue(try service.presets().isEmpty)
    }

    func testCurrentStartWindow() {
        let schedule = MeetingPresetSchedule(weekdays: [3], startMinute: 600, durationMinutes: 60) // 수 10:00
        XCTAssertNil(schedule.currentStart(at: at("2026-12-23", 9, 49), calendar: calendar))
        XCTAssertEqual(schedule.currentStart(at: at("2026-12-23", 9, 50), calendar: calendar), at("2026-12-23", 10))
        XCTAssertNotNil(schedule.currentStart(at: at("2026-12-23", 10, 59), calendar: calendar))
        XCTAssertNil(schedule.currentStart(at: at("2026-12-23", 11), calendar: calendar))
        XCTAssertNil(schedule.currentStart(at: at("2026-12-24", 10), calendar: calendar))
    }

    func testWindowCrossesMidnightInBothDirections() {
        let late = MeetingPresetSchedule(weekdays: [3], startMinute: 23 * 60 + 30, durationMinutes: 60)
        XCTAssertEqual(late.currentStart(at: at("2026-12-24", 0, 15), calendar: calendar), at("2026-12-23", 23, 30))
        let early = MeetingPresetSchedule(weekdays: [4], startMinute: 5)
        XCTAssertEqual(early.currentStart(at: at("2026-12-23", 23, 56), calendar: calendar), at("2026-12-24", 0, 5))
    }

    func testDueExcludesPresetAlreadyStartedThisTimeOnly() throws {
        let now = at("2026-12-23", 10, 5)
        let service = MeetingPresetService(repo: try repo(now))
        let saved = try service.save(name: "회의", content: .init(), schedule: .init(weekdays: [3], startMinute: 600))
        XCTAssertEqual(MeetingPresetService.due(try service.presets(), at: now, calendar: calendar).map(\.id), [saved.id])
        _ = try service.createMeeting(presetID: saved.id)
        let started = try service.presets()
        XCTAssertTrue(MeetingPresetService.due(started, at: now, calendar: calendar).isEmpty)
        XCTAssertEqual(MeetingPresetService.due(started, at: at("2026-12-30", 10), calendar: calendar).count, 1)
    }

    func testRemindersPickNearestOccurrencesWithinLimit() throws {
        let now = at("2026-12-23", 10) // 수
        let service = MeetingPresetService(repo: try repo(now))
        try service.save(name: "매일", content: .init(), schedule: .init(weekdays: [1, 2, 3, 4, 5], startMinute: 600))
        try service.save(name: "알림 없음", content: .init())
        let all = MeetingStartReminder.plan(presets: try service.presets(), now: now, calendar: calendar)
        XCTAssertEqual(all.map(\.weekday), [4, 5, 1, 2, 3], "정각에 시작한 이번 회차 다음부터 센다")
        XCTAssertEqual(MeetingStartReminder.plan(presets: try service.presets(), now: now, calendar: calendar, limit: 2).map(\.weekday), [4, 5])
    }
}
