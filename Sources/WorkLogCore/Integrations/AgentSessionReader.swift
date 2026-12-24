import Foundation

public enum AgentSessionTool: String, Codable, CaseIterable, Sendable {
    case claude, codex, opencode
    public var title: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .opencode: return "opencode"
        }
    }
}

/// One session's part of one work day. Text is redacted and shortened when it is read;
/// tool output, file contents and reasoning are never collected.
public struct AgentSession: Equatable, Sendable {
    public var tool: AgentSessionTool
    public var id: String
    /// Last component of the working directory. The full path stays on this Mac.
    public var folder: String
    public var branch: String?
    public var title: String?
    public var workDate: WorkDate
    public var endedAt: Date
    public var requests: [String]
    public var result: String?
}

/// Reads the session files the agents already keep on this Mac, without changing them.
/// It opens only the session stores below, never the agents' settings or sign-in files.
public struct AgentSessionReader: Sendable {
    public static let maximumRequests = 8
    static let requestLength = 400, resultLength = 1_200
    private let home: URL
    /// Work Log's own AI calls also leave Codex sessions; they are not the user's work.
    private let excludedDirectories: [String]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, excludedDirectories: [URL] = []) {
        self.home = home
        self.excludedDirectories = excludedDirectories.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
    }

    public func sessions(in range: DateRange, tools: Set<AgentSessionTool>, calendar: WorkCalendar) throws -> [AgentSession] {
        var result: [AgentSession] = []
        let since = calendar.startOfDay(range.start)
        if tools.contains(.claude) {
            for file in try files(under: ".claude/projects", modifiedSince: since) {
                result += try claude(file, range: range, calendar: calendar)
            }
        }
        if tools.contains(.codex) {
            for file in try files(under: ".codex/sessions", modifiedSince: since) {
                result += try codex(file, range: range, calendar: calendar)
            }
        }
        if tools.contains(.opencode) { result += try opencode(range: range, since: since, calendar: calendar) }
        return result.sorted { ($0.endedAt, $0.id) < ($1.endedAt, $1.id) }
    }

    // MARK: - Claude Code

    private func claude(_ file: URL, range: DateRange, calendar: WorkCalendar) throws -> [AgentSession] {
        var builder = Builder(tool: .claude, id: file.deletingPathExtension().lastPathComponent, range: range, calendar: calendar)
        try eachObject(in: file, containing: ["\"user\"", "\"assistant\"", "\"ai-title\""]) { object in
            let type = object["type"] as? String
            if type == "ai-title" { builder.title = object["aiTitle"] as? String; return }
            guard type == "user" || type == "assistant", object["isSidechain"] as? Bool != true,
                  let at = (object["timestamp"] as? String).flatMap(SQLDate.parse),
                  let message = object["message"] as? [String: Any] else { return }
            // The shell may move during a session; the folder it started in is what the work belongs to.
            builder.directory = builder.directory ?? object["cwd"] as? String
            builder.branch = object["gitBranch"] as? String ?? builder.branch
            let text = Self.text(message["content"])
            if type == "assistant" { builder.addResult(text, at: at); return }
            // Tool results, hook output and messages from other agents also arrive as "user".
            guard object["isMeta"] as? Bool != true, object["toolUseResult"] == nil,
                  !["task_notification", "peer"].contains(object["turnOrigin"] as? String ?? "") else { return }
            builder.addRequest(text, at: at)
        }
        return sessions(builder)
    }

    // MARK: - Codex

    private func codex(_ file: URL, range: DateRange, calendar: WorkCalendar) throws -> [AgentSession] {
        var builder = Builder(tool: .codex, id: file.deletingPathExtension().lastPathComponent, range: range, calendar: calendar)
        var isSubagent = false
        try eachObject(in: file, containing: ["\"session_meta\"", "\"message\""]) { object in
            guard !isSubagent, let payload = object["payload"] as? [String: Any] else { return }
            if object["type"] as? String == "session_meta" {
                // A subagent repeats part of its parent's work.
                isSubagent = payload["source"] is [String: Any]
                builder.directory = payload["cwd"] as? String
                builder.branch = (payload["git"] as? [String: Any])?["branch"] as? String
                return
            }
            guard object["type"] as? String == "response_item", payload["type"] as? String == "message",
                  let at = (object["timestamp"] as? String).flatMap(SQLDate.parse) else { return }
            let text = Self.text(payload["content"])
            switch payload["role"] as? String {
            case "user": builder.addRequest(text, at: at)
            case "assistant" where payload["phase"] as? String != "commentary": builder.addResult(text, at: at)
            default: break
            }
        }
        return isSubagent ? [] : sessions(builder)
    }

    // MARK: - opencode

    private func opencode(range: DateRange, since: Date, calendar: WorkCalendar) throws -> [AgentSession] {
        let file = home.appendingPathComponent(".local/share/opencode/opencode.db")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let db = try SQLiteDatabase(path: file.path, readOnly: true)
        defer { db.close() }
        guard try db.scalarInt("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name IN ('session_v2','session_message')") == 2 else {
            throw WorkLogError.validation("이 버전의 opencode 세션 형식은 지원하지 않습니다.")
        }
        let rows = try db.queryV("""
            SELECT s.id, s.directory, s.title, m.type, m.data, m.time_created
            FROM session_v2 s JOIN session_message m ON m.session_id = s.id
            WHERE s.parent_id IS NULL AND s.time_updated >= ? AND m.type IN ('user','assistant')
            ORDER BY s.id, m.seq
            """, Int(since.timeIntervalSince1970 * 1_000))
        var builders: [Builder] = []
        for row in rows {
            guard let id = row.string("id"), let milliseconds = row.int("time_created"),
                  let data = row.data("data"),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if builders.last?.id != id {
                var builder = Builder(tool: .opencode, id: id, range: range, calendar: calendar)
                builder.directory = row.string("directory"); builder.title = row.string("title")
                builders.append(builder)
            }
            let at = Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
            if row.string("type") == "user" { builders[builders.count - 1].addRequest(object["text"] as? String ?? "", at: at) }
            else { builders[builders.count - 1].addResult(Self.text(object["content"]), at: at) }
        }
        return builders.flatMap(sessions)
    }

    // MARK: - Shared

    private struct Builder {
        let tool: AgentSessionTool, id: String, range: DateRange, calendar: WorkCalendar
        var directory: String?, branch: String?, title: String?
        var days: [WorkDate: (endedAt: Date, requests: [String], result: String?)] = [:]

        mutating func addRequest(_ text: String, at: Date) {
            let text = AgentSessionReader.userText(text)
            guard !text.isEmpty else { return }
            update(at) { day in
                if day.requests.count < AgentSessionReader.maximumRequests {
                    day.requests.append(AgentSessionReader.shortened(text, AgentSessionReader.requestLength))
                }
            }
        }
        /// The last answer of the day is the closest thing to a result.
        mutating func addResult(_ text: String, at: Date) {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            update(at) { $0.result = AgentSessionReader.shortened(text, AgentSessionReader.resultLength) }
        }
        private mutating func update(_ at: Date, _ change: (inout (endedAt: Date, requests: [String], result: String?)) -> Void) {
            let date = calendar.workDate(of: at)
            guard range.contains(date) else { return }
            var day = days[date] ?? (at, [], nil)
            day.endedAt = max(day.endedAt, at)
            change(&day)
            days[date] = day
        }
    }

    private func sessions(_ builder: Builder) -> [AgentSession] {
        guard let directory = builder.directory, !directory.isEmpty else { return [] }
        let url = URL(fileURLWithPath: directory).standardizedFileURL
        let path = url.resolvingSymlinksInPath().path
        guard !excludedDirectories.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return [] }
        let folder = path == home.standardizedFileURL.resolvingSymlinksInPath().path ? "홈 폴더" : url.lastPathComponent
        return builder.days.compactMap { date, day in
            // A day without a request only continued in the background.
            guard !day.requests.isEmpty else { return nil }
            return AgentSession(tool: builder.tool, id: builder.id, folder: folder,
                branch: builder.branch.flatMap { $0.isEmpty || $0 == "HEAD" ? nil : $0 },
                title: builder.title.map { Self.shortened($0, 120) }, workDate: date, endedAt: day.endedAt,
                requests: day.requests, result: day.result)
        }
    }

    private static let injectedBlock = try! NSRegularExpression(
        pattern: "<(system-reminder|pasted_content|environment_context|user_instructions|command-[a-z]+|local-command-[a-z]+)\\b[^>]*>[\\s\\S]*?</\\1>")

    /// What the user typed, without the context the agent or the user attached around it.
    static func userText(_ text: String) -> String {
        let text = injectedBlock.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("<") || text.hasPrefix("# AGENTS.md") ? "" : text
    }

    static func shortened(_ text: String, _ length: Int) -> String {
        // Redact first: a cut-off token no longer looks like one.
        let redacted = SensitiveText.redacted(String(text.prefix(20_000))).trimmingCharacters(in: .whitespacesAndNewlines)
        return redacted.count > length ? String(redacted.prefix(length)) + "…" : redacted
    }

    private static func text(_ content: Any?) -> String {
        if let text = content as? String { return text }
        return (content as? [[String: Any]] ?? []).compactMap { block in
            ["text", "input_text", "output_text"].contains(block["type"] as? String ?? "") ? block["text"] as? String : nil
        }.joined(separator: "\n")
    }

    private func files(under path: String, modifiedSince since: Date) throws -> [URL] {
        let root = home.appendingPathComponent(path, isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) else {
            throw WorkLogError.storage("세션 폴더를 읽지 못했습니다.")
        }
        return enumerator.compactMap { $0 as? URL }.filter { url in
            guard url.pathExtension == "jsonl", !url.pathComponents.contains("subagents"),
                  let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]) else { return false }
            return values.isRegularFile == true && (values.contentModificationDate ?? .distantPast) >= since
        }.sorted { $0.path < $1.path }
    }

    /// Session files reach hundreds of megabytes, mostly tool output. Read in chunks and parse only candidate lines.
    private func eachObject(in file: URL, containing markers: [String], _ body: ([String: Any]) -> Void) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let markers = markers.map { Data($0.utf8) }
        var pending = Data()
        func parse(_ line: Data) {
            guard line.count <= 4_194_304, markers.contains(where: { line.range(of: $0) != nil }),
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
            body(object)
        }
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            pending.append(chunk)
            var start = pending.startIndex
            while let newline = pending[start...].firstIndex(of: 0x0A) {
                parse(pending.subdata(in: start..<newline))
                start = pending.index(after: newline)
            }
            pending = pending.subdata(in: start..<pending.endIndex)
        }
        if !pending.isEmpty { parse(pending) }
    }
}
