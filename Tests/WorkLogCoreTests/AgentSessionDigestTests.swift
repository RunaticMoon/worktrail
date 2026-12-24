import Foundation
import XCTest
@testable import WorkLogCore

/// 로컬 AI 세션 읽기와 하루 정리. 임시 홈 폴더의 가짜 세션만 쓰며 실제 세션 폴더를 읽지 않는다.
final class AgentSessionDigestTests: XCTestCase {
    private let calendar = WorkCalendar()
    private let today = WorkDate("2026-10-12")!
    private let day = WorkDate("2026-10-11")!
    private let fakeToken = "ghp_" + String(repeating: "a1B2", count: 9)

    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("wl-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    private func write(_ lines: [[String: Any]], to path: String, home: URL) throws {
        let file = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = try lines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n")
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: calendar.startOfDay(today)], ofItemAtPath: file.path)
    }

    private func claude(_ type: String, _ text: Any, _ extra: [String: Any] = [:], cwd: String = "/work/pay",
                        at: String = "2026-10-11T03:00:00.000Z") -> [String: Any] {
        ["type": type, "timestamp": at, "cwd": cwd, "gitBranch": "feature/retry", "message": ["role": type, "content": text]]
            .merging(extra) { $1 }
    }

    private func range() -> DateRange { DateRange(start: day, endExclusive: today) }

    // MARK: - 읽기

    func testClaudeSessionKeepsOnlyTypedRequestsAndTheLastAnswer() throws {
        let home = try makeHome()
        try write([
            claude("user", "재시도 처리를 추가해줘 <system-reminder>내부 문구</system-reminder> 토큰은 \(fakeToken)"),
            claude("user", [["type": "tool_result", "content": "도구 출력 원문"]], ["toolUseResult": "도구 출력 원문"]),
            claude("user", "메타 문구", ["isMeta": true]),
            claude("user", "하위 작업 문구", ["isSidechain": true]),
            claude("assistant", [["type": "thinking", "thinking": "생각 원문"], ["type": "text", "text": "처음 답"]]),
            claude("assistant", [["type": "text", "text": "재시도를 추가하고 테스트를 통과했습니다."]], cwd: "/work/pay/Sources", at: "2026-10-11T04:00:00.000Z"),
            claude("user", "다음 날 요청", at: "2026-10-12T03:00:00.000Z"),
        ], to: ".claude/projects/pay/one.jsonl", home: home)
        let sessions = try AgentSessionReader(home: home).sessions(in: range(), tools: [.claude], calendar: calendar)
        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(session.folder, "pay"); XCTAssertEqual(session.branch, "feature/retry"); XCTAssertEqual(session.workDate, day)
        XCTAssertEqual(session.requests.count, 1)
        XCTAssertTrue(session.requests[0].hasPrefix("재시도 처리를 추가해줘"))
        XCTAssertFalse(session.requests[0].contains(fakeToken)); XCTAssertFalse(session.requests[0].contains("내부 문구"))
        XCTAssertEqual(session.result, "재시도를 추가하고 테스트를 통과했습니다.")
    }

    func testCodexSkipsSubagentsAndExcludedDirectories() throws {
        let home = try makeHome()
        func lines(source: Any, cwd: String) -> [[String: Any]] {
            [["type": "session_meta", "timestamp": "2026-10-11T03:00:00Z", "payload": ["cwd": cwd, "source": source, "git": ["branch": "main"]]],
             ["type": "response_item", "timestamp": "2026-10-11T03:00:00Z", "payload": ["type": "message", "role": "user",
                "content": [["type": "input_text", "text": "<environment_context>경로</environment_context>"]]]],
             ["type": "response_item", "timestamp": "2026-10-11T03:01:00Z", "payload": ["type": "message", "role": "user",
                "content": [["type": "input_text", "text": "버그를 고쳐줘"]]]],
             ["type": "response_item", "timestamp": "2026-10-11T03:02:00Z", "payload": ["type": "message", "role": "assistant",
                "content": [["type": "output_text", "text": "고쳤습니다."]]]]]
        }
        try write(lines(source: "cli", cwd: "/work/web"), to: ".codex/sessions/2026/10/11/a.jsonl", home: home)
        try write(lines(source: ["subagent": "x"], cwd: "/work/web"), to: ".codex/sessions/2026/10/11/b.jsonl", home: home)
        try write(lines(source: "cli", cwd: "/data/worklog/staging"), to: ".codex/sessions/2026/10/11/c.jsonl", home: home)
        try write([["auth": fakeToken]], to: ".codex/auth.json", home: home)
        let sessions = try AgentSessionReader(home: home, excludedDirectories: [URL(fileURLWithPath: "/data/worklog")])
            .sessions(in: range(), tools: [.codex], calendar: calendar)
        XCTAssertEqual(sessions.map(\.id), ["a"])
        XCTAssertEqual(sessions.first?.requests, ["버그를 고쳐줘"]); XCTAssertEqual(sessions.first?.result, "고쳤습니다.")
    }

    func testOpencodeDatabaseIsReadAndAnUnknownFormatIsReported() throws {
        let home = try makeHome()
        let file = home.appendingPathComponent(".local/share/opencode/opencode.db")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let db = try SQLiteDatabase(path: file.path)
        try db.execute("CREATE TABLE session_v2 (id TEXT, directory TEXT, title TEXT, parent_id TEXT, time_updated INTEGER);")
        let reader = AgentSessionReader(home: home)
        XCTAssertThrowsError(try reader.sessions(in: range(), tools: [.opencode], calendar: calendar))
        try db.execute("CREATE TABLE session_message (session_id TEXT, seq INTEGER, type TEXT, data TEXT, time_created INTEGER);")
        let at = Int(calendar.startOfDay(day).timeIntervalSince1970 * 1_000) + 3_600_000
        for (id, parent) in [("s1", nil), ("s2", "s1")] as [(String, String?)] {
            try db.runV("INSERT INTO session_v2 VALUES (?, ?, ?, ?, ?)", id, "/work/api", "API 정리", parent, at)
            try db.runV("INSERT INTO session_message VALUES (?, ?, ?, ?, ?)", id, 1, "user", #"{"text":"API를 정리해줘"}"#, at)
            try db.runV("INSERT INTO session_message VALUES (?, ?, ?, ?, ?)", id, 2, "assistant", #"{"content":[{"type":"text","text":"정리했습니다."}]}"#, at + 1)
        }
        db.close()
        let sessions = try reader.sessions(in: range(), tools: [.opencode], calendar: calendar)
        XCTAssertEqual(sessions.map(\.id), ["s1"], "하위 세션은 부모와 겹치므로 뺀다")
        XCTAssertEqual(sessions.first?.requests, ["API를 정리해줘"]); XCTAssertEqual(sessions.first?.result, "정리했습니다.")
    }

    // MARK: - 하루 정리

    private func environment(_ provider: IssueScriptedProvider, home: URL) throws -> (AppEnvironment, AgentSessionDigestService) {
        let root = try makeHome()
        let env = try AppEnvironment.open(AppEnvironmentOptions(
            paths: AppPaths(dataRoot: root.appendingPathComponent("data"), backupRoot: root.appendingPathComponent("backup")),
            keyStore: InMemoryVaultKeyStore(), authenticator: MockDeviceAuthenticator(), pasteboard: InMemoryPasteboard(),
            aiProvider: provider, clock: FixedClock(calendar.startOfDay(today).addingTimeInterval(36_000)), ids: SequentialIDGenerator()))
        try env.templates.seedDefaults()
        let runner = AIJobRunner(repo: env.repo, provider: provider, stagingRoot: root.appendingPathComponent("staging"))
        return (env, AgentSessionDigestService(repo: env.repo, runner: runner, reader: AgentSessionReader(home: home)))
    }

    private func output(_ groups: [(String, Bool, String)]) -> String {
        let items = groups.map { #"{"groupId":"\#($0.0)","hasWork":\#($0.1),"title":"\#($0.2)","points":["세부 내용"]}"# }
        return #"{"schemaVersion":1,"jobType":"session_digest","groups":[\#(items.joined(separator: ","))]}"#
    }

    func testDigestMakesOneRecordPerFolderOnceAndNeverRestoresDeletedOnes() async throws {
        let home = try makeHome(), provider = IssueScriptedProvider()
        try write([claude("user", "재시도 추가")], to: ".claude/projects/pay/one.jsonl", home: home)
        try write([claude("user", "안녕", cwd: "/work/zoo")], to: ".claude/projects/zoo/two.jsonl", home: home)
        let (env, service) = try environment(provider, home: home)
        provider.outputs = [output([("group-1", true, "재시도 처리 추가"), ("group-2", false, "")])]

        let result = try await service.run(tools: [.claude])
        XCTAssertEqual(result.recordCount, 1); XCTAssertTrue(result.issues.isEmpty)
        XCTAssertEqual(result.importedRange, DateRange(start: day, endExclusive: today))
        let record = try XCTUnwrap(env.repo.importedActivityRecords(on: day).first)
        XCTAssertEqual(record.source, .agent); XCTAssertEqual(record.display.title, "재시도 처리 추가")
        XCTAssertTrue(record.memo.body.contains("Claude Code"))
        XCTAssertTrue(try env.repo.memos(on: day).isEmpty, "일반 메모 목록에는 섞이지 않는다")
        XCTAssertFalse(try XCTUnwrap(provider.inputs.first).payloadJSON.contains("/work/"), "전체 경로는 보내지 않는다")

        _ = try await service.run(tools: [.claude])
        XCTAssertEqual(provider.inputs.count, 1, "끝난 날은 다시 부르지 않는다")
        try env.repo.softDeleteMemo(id: record.id)
        provider.outputs = [output([("group-1", false, "")])]
        _ = try await service.run(tools: [.claude], retry: true)
        XCTAssertTrue(try env.repo.importedActivityRecords(on: day).isEmpty)
        XCTAssertFalse(try XCTUnwrap(provider.inputs.last).payloadJSON.contains("재시도 추가"), "지운 폴더는 다시 정리하지 않는다")
    }

    func testFailedDayStaysPendingAndUnknownGroupIsRejected() async throws {
        let home = try makeHome(), provider = IssueScriptedProvider()
        try write([claude("user", "재시도 추가")], to: ".claude/projects/pay/one.jsonl", home: home)
        let (env, service) = try environment(provider, home: home)
        provider.outputs = [output([("group-9", true, "없는 묶음")]), output([("group-9", true, "없는 묶음")])]
        let failed = try await service.run(tools: [.claude])
        XCTAssertEqual(failed.recordCount, 0); XCTAssertEqual(failed.issues.count, 1)
        XCTAssertFalse(try env.repo.agentDigestCompleted(on: day))
        provider.outputs = [output([("group-1", true, "재시도 처리 추가")])]
        let recovered = try await service.run(tools: [.claude], retry: true)
        XCTAssertEqual(recovered.recordCount, 1)
        XCTAssertTrue(try env.repo.agentDigestCompleted(on: day))
    }

    func testInvalidAnswerForOneDayDoesNotBlockLaterDaysButAConnectionFailureStops() async throws {
        let home = try makeHome(), provider = IssueScriptedProvider()
        let earlier = WorkDate("2026-10-10")!
        try write([claude("user", "먼저 한 일", at: "2026-10-10T03:00:00.000Z"), claude("user", "나중 일")],
                  to: ".claude/projects/pay/one.jsonl", home: home)
        let (env, service) = try environment(provider, home: home)
        provider.outputs = [output([("group-9", true, "x")]), output([("group-9", true, "x")]), output([("group-1", true, "나중 정리")])]
        let result = try await service.run(tools: [.claude])
        XCTAssertEqual(result.recordCount, 1); XCTAssertEqual(result.issues.count, 1)
        XCTAssertFalse(try env.repo.agentDigestCompleted(on: earlier)); XCTAssertTrue(try env.repo.agentDigestCompleted(on: day))

        let other = IssueScriptedProvider()
        let (_, stopped) = try environment(other, home: home)
        let failed = try await stopped.run(tools: [.claude])
        XCTAssertEqual(other.inputs.count, 1, "연결 실패를 날짜마다 반복하지 않는다"); XCTAssertEqual(failed.issues.count, 1)
    }

    func testSessionRecordsAppearInDetailedReportsButNotUnlinkedInSubmission() async throws {
        let home = try makeHome(), provider = IssueScriptedProvider()
        try write([claude("user", "재시도 추가")], to: ".claude/projects/pay/one.jsonl", home: home)
        let (env, service) = try environment(provider, home: home)
        provider.outputs = [output([("group-1", true, "재시도 처리 추가")])]
        _ = try await service.run(tools: [.claude])
        let daily = try await env.reports.generatePerformance(periodType: .daily, containing: day, mode: .userRequested, useAI: false)
        guard case .created(let version) = daily.outcome else { return XCTFail("\(daily.outcome)") }
        XCTAssertTrue(version.content.contains(PerformanceComposer.agentHeading)); XCTAssertTrue(version.content.contains("재시도 처리 추가"))
        let submission = try await env.reports.generateSubmission(reportDate: today, mode: .userRequested, useAI: false)
        guard case .created(let weekly) = submission.outcome else { return XCTFail("\(submission.outcome)") }
        XCTAssertFalse(weekly.content.contains("재시도 처리 추가"))
    }

    // MARK: - 인증 정보 검사

    func testOutputGuardAllowsWordsFromTheInputButNotNewValues() {
        let outputGuard = AIOutputGuard()
        XCTAssertTrue(outputGuard.containsSensitiveContent("access_token 갱신", input: "다른 내용"))
        XCTAssertFalse(outputGuard.containsSensitiveContent("access_token 갱신", input: "PR: access_token 갱신"))
        XCTAssertTrue(outputGuard.containsSensitiveContent("access_token: \(fakeToken)", input: "PR: access_token 갱신"))
    }
}
