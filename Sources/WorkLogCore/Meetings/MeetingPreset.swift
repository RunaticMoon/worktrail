import Foundation

/// 자주 하는 회의의 제목·분류·녹음 방식을 미리 저장한 양식. 회의 기록이 아니므로 검색·AI·보고서에 쓰지 않는다.
public struct MeetingPreset: Hashable, Sendable, Identifiable {
    public var id: String
    /// 시작할 때 만들어지는 회의의 제목이기도 하다.
    public var name: String
    public var content: MeetingPresetContent
    public var schedule: MeetingPresetSchedule?
    public var createdAt: Date
    public var updatedAt: Date
    public var lastStartedAt: Date?
}

public struct MeetingPresetContent: Codable, Hashable, Sendable {
    public var projectIDs: [String] = []
    public var tagIDs: [String] = []
    public var participants: [String] = []
    public var agenda: String = ""
    /// 새 회의의 ‘직접 작성한 메모’에 미리 채울 서식.
    public var notes: String = ""
    /// 온라인 회의면 녹음할 앱. nil이면 마이크만 녹음한다.
    public var application: MeetingPresetApplication?
    public init(projectIDs: [String] = [], tagIDs: [String] = [], participants: [String] = [],
                agenda: String = "", notes: String = "", application: MeetingPresetApplication? = nil) {
        self.projectIDs = projectIDs; self.tagIDs = tagIDs; self.participants = participants
        self.agenda = agenda; self.notes = notes; self.application = application
    }
}

public struct MeetingPresetApplication: Codable, Hashable, Sendable {
    public var bundleID: String
    public var name: String
    public init(bundleID: String, name: String) { self.bundleID = bundleID; self.name = name }
}

/// 매주 반복하는 시작 시각. 알림과 ‘지금 회의’ 표시에만 쓰며 녹음을 자동으로 시작하지 않는다.
public struct MeetingPresetSchedule: Codable, Hashable, Sendable {
    /// ISO 요일(월 1 … 일 7), 오름차순.
    public var weekdays: [Int]
    /// 업무 시간대 자정부터의 분.
    public var startMinute: Int
    public var durationMinutes: Int
    public static let leadMinutes = 10

    public init(weekdays: [Int], startMinute: Int, durationMinutes: Int = 60) {
        self.weekdays = Set(weekdays).sorted(); self.startMinute = startMinute; self.durationMinutes = durationMinutes
    }

    public var isValid: Bool {
        !weekdays.isEmpty && weekdays.allSatisfy { (1...7).contains($0) }
            && (0..<1440).contains(startMinute) && (5...720).contains(durationMinutes)
    }

    public var timeLabel: String { String(format: "%02d:%02d", startMinute / 60, startMinute % 60) }

    /// 지금 진행 중이거나 곧(10분 안에) 시작하는 회차의 시작 시각.
    public func currentStart(at now: Date, calendar: WorkCalendar) -> Date? {
        // 자정을 넘기는 회의와 자정 직후 회의의 사전 표시까지 포함한다.
        starts(around: now, days: -1...1, calendar: calendar).last {
            $0.addingTimeInterval(-Double(Self.leadMinutes * 60)) <= now
                && now < $0.addingTimeInterval(Double(durationMinutes * 60))
        }
    }

    public func nextStart(after now: Date, calendar: WorkCalendar) -> Date? {
        starts(around: now, days: 0...7, calendar: calendar).first { $0 > now }
    }

    private func starts(around now: Date, days: ClosedRange<Int>, calendar: WorkCalendar) -> [Date] {
        guard isValid else { return [] }
        let today = calendar.workDate(of: now)
        return days.compactMap { offset in
            let date = calendar.adding(days: offset, to: today)
            guard weekdays.contains(calendar.isoWeekday(date)) else { return nil }
            return calendar.calendar.date(bySettingHour: startMinute / 60, minute: startMinute % 60, second: 0,
                                          of: calendar.startOfDay(date))
        }
    }
}

/// 요일별 주간 반복 알림 한 건. OS 예약 한도를 나눠 쓰도록 가까운 회차부터 고른다.
public struct MeetingStartReminder: Hashable, Sendable, Identifiable {
    public var presetID: String
    public var name: String
    /// ISO 요일(월 1 … 일 7)
    public var weekday: Int
    public var minute: Int
    public var id: String { "\(presetID).\(weekday)" }

    public static func plan(presets: [MeetingPreset], now: Date, calendar: WorkCalendar, limit: Int = 30) -> [MeetingStartReminder] {
        presets.flatMap { preset -> [(Date, MeetingStartReminder)] in
            guard let schedule = preset.schedule else { return [] }
            return schedule.weekdays.compactMap { day in
                MeetingPresetSchedule(weekdays: [day], startMinute: schedule.startMinute,
                                      durationMinutes: schedule.durationMinutes)
                    .nextStart(after: now, calendar: calendar)
                    .map { ($0, MeetingStartReminder(presetID: preset.id, name: preset.name, weekday: day,
                                                     minute: schedule.startMinute)) }
            }
        }
        .sorted { ($0.0, $0.1.id) < ($1.0, $1.1.id) }
        .prefix(max(0, limit)).map(\.1)
    }
}

public final class MeetingPresetService: @unchecked Sendable {
    public let repo: WorkRepository
    public init(repo: WorkRepository) { self.repo = repo }

    public func presets() throws -> [MeetingPreset] {
        try repo.db.query("SELECT * FROM meeting_preset ORDER BY name COLLATE NOCASE ASC, id ASC").map(decode)
    }

    public func preset(id: String) throws -> MeetingPreset? {
        try repo.db.queryOneV("SELECT * FROM meeting_preset WHERE id = ?", id).map(decode)
    }

    /// id가 nil이면 새로 만든다.
    @discardableResult
    public func save(id: String? = nil, name: String, content: MeetingPresetContent,
                     schedule: MeetingPresetSchedule? = nil) throws -> MeetingPreset {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= MeetingLimits.titleBytes else {
            throw WorkLogError.validation("프리셋 이름을 입력하고 길이를 확인해 주세요.")
        }
        guard content.notes.utf8.count <= MeetingLimits.notesBytes, content.agenda.utf8.count <= MeetingLimits.notesBytes,
              content.participants.count <= 100, content.participants.allSatisfy({ $0.utf8.count <= 1000 }) else {
            throw WorkLogError.validation("프리셋 입력 크기를 확인해 주세요.")
        }
        if let schedule, !schedule.isValid { throw WorkLogError.validation("반복할 요일과 시작 시각을 확인해 주세요.") }
        let now = repo.clock.now()
        let contentJSON = try StableJSON.string(content)
        let scheduleJSON = try schedule.map { try StableJSON.string($0) }
        return try repo.db.transaction {
            let target = id ?? repo.ids.make()
            if id == nil {
                try repo.db.runV("""
                    INSERT INTO meeting_preset (id, name, content_json, schedule_json, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """, target, name, contentJSON, scheduleJSON, now, now)
            } else {
                guard try preset(id: target) != nil else { throw WorkLogError.notFound("회의 프리셋") }
                try repo.db.runV("UPDATE meeting_preset SET name = ?, content_json = ?, schedule_json = ?, updated_at = ? WHERE id = ?",
                                 name, contentJSON, scheduleJSON, now, target)
            }
            guard let saved = try preset(id: target) else { throw WorkLogError.notFound("회의 프리셋") }
            return saved
        }
    }

    /// 프리셋만 지운다. 이 프리셋으로 만든 회의록은 그대로 남는다.
    public func delete(id: String) throws {
        try repo.db.runV("DELETE FROM meeting_preset WHERE id = ?", id)
    }

    /// 프리셋 내용으로 오늘 회의록을 만든다. 그사이 삭제된 프로젝트·태그는 빼고 만들어 시작을 막지 않는다.
    public func createMeeting(presetID: String) throws -> Meeting {
        try repo.db.transaction {
            guard let preset = try preset(id: presetID) else { throw WorkLogError.notFound("회의 프리셋") }
            let now = repo.clock.now()
            let meetings = MeetingService(repo: repo)
            let meeting = try meetings.create(title: preset.name, notes: preset.content.notes)
            let tags = Set(try repo.tags().map(\.id))
            let metadata = MeetingMetadata(
                projectIDs: try preset.content.projectIDs.filter { try repo.project(id: $0) != nil },
                tagIDs: preset.content.tagIDs.filter(tags.contains),
                participants: preset.content.participants, agenda: preset.content.agenda, occurredAt: now)
            let updated = try meetings.updateMetadata(meetingID: meeting.id, expectedRevision: meeting.revision, metadata: metadata)
            try repo.db.runV("UPDATE meeting_preset SET last_started_at = ? WHERE id = ?", now, presetID)
            return updated
        }
    }

    /// 지금 시작할 회의. 이번 회차에 이미 시작한 프리셋은 제외한다.
    public static func due(_ presets: [MeetingPreset], at now: Date, calendar: WorkCalendar) -> [MeetingPreset] {
        presets.compactMap { preset -> (Date, MeetingPreset)? in
            guard let start = preset.schedule?.currentStart(at: now, calendar: calendar) else { return nil }
            let opened = start.addingTimeInterval(-Double(MeetingPresetSchedule.leadMinutes * 60))
            if let last = preset.lastStartedAt, last >= opened { return nil }
            return (start, preset)
        }
        .sorted { ($0.0, $0.1.name) < ($1.0, $1.1.name) }.map(\.1)
    }

    private func decode(_ row: SQLRow) throws -> MeetingPreset {
        guard let id = row.string("id"), let name = row.string("name"), let content = row.string("content_json"),
              let createdAt = row.date("created_at"), let updatedAt = row.date("updated_at") else {
            throw WorkLogError.storage("회의 프리셋 저장 형식이 올바르지 않습니다.")
        }
        return MeetingPreset(id: id, name: name,
            content: try StableJSON.decode(MeetingPresetContent.self, from: content),
            schedule: try row.string("schedule_json").map { try StableJSON.decode(MeetingPresetSchedule.self, from: $0) },
            createdAt: createdAt, updatedAt: updatedAt, lastStartedAt: row.date("last_started_at"))
    }
}
