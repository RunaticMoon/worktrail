import Foundation
import XCTest
@testable import WorkLogCore

/// 실제 DeepSeek 응답에서 확인한 실패의 회귀 테스트. 네트워크는 쓰지 않는다.
final class AIReliabilityTests: XCTestCase {
    private let monday = WorkDate("2026-10-12")!
    private let calendar = WorkCalendar()
    private var now: Date { calendar.startOfDay(monday).addingTimeInterval(36_000) }

    private func environment(_ provider: AIProvider) throws -> AppEnvironment {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wl-reliability-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let env = try AppEnvironment.open(AppEnvironmentOptions(
            paths: AppPaths(dataRoot: root.appendingPathComponent("data"), backupRoot: root.appendingPathComponent("backup")),
            keyStore: InMemoryVaultKeyStore(), authenticator: MockDeviceAuthenticator(), pasteboard: InMemoryPasteboard(),
            aiProvider: provider, clock: FixedClock(now), ids: SequentialIDGenerator()))
        try env.templates.seedDefaults()
        return env
    }

    private func day(_ value: Int) -> WorkDate { WorkDate(year: 2026, month: 10, day: value) }

    // MARK: - 상세 리포트 계약

    func testEveryPerformanceRequestCarriesTheOutputContractAfterTheLanguageDirective() async throws {
        for period in PeriodType.allCases where period != .yearly {
            let provider = MockAIProvider()
            let env = try environment(provider)
            let task = try env.tasks.createTask(title: "검색 개선", initialStatus: .inProgress, workDate: day(5))
            _ = try env.tasks.addActivity(taskId: task.id, body: "색인 적용", workDate: day(5))
            _ = try await env.reports.generatePerformance(periodType: period, containing: day(5), mode: .userRequested, useAI: true)
            let instructions = try XCTUnwrap(provider.receivedInputs.first).instructions
            let schema = try StableJSON.string(PerformanceOutputSchema.schema)
            XCTAssertTrue(instructions.hasSuffix(schema), "\(period)")
            let directive = try XCTUnwrap(instructions.range(of: SourceLanguage.korean.outputDirective))
            let contract = try XCTUnwrap(instructions.range(of: "앱 필수 상세 리포트 계약:"))
            XCTAssertLessThan(directive.upperBound, contract.lowerBound)
        }
    }

    func testPerformanceSchemaMatchesDraftFields() throws {
        let draft = PerformanceDraft(periodType: .daily, title: "t", sections: [
            PerformanceSection(heading: "h", projectIds: [], items: [
                PerformanceItem(itemId: "i", taskIds: [], projectIds: [], kind: .unknown, text: "x", evidenceIds: [])])],
            missingEvidence: [MissingEvidence(taskId: "t", field: "f", reason: "r")])
        let encoded = try JSONDecoder().decode(JSONValue.self, from: Data(try StableJSON.string(draft).utf8))
        func check(_ value: JSONValue?, _ schema: JSONValue?, _ path: String) {
            guard case .object(let object)? = value, case .object(let properties)? = schema?["properties"] else {
                return XCTFail(path)
            }
            XCTAssertEqual(Set(object.keys), Set(properties.keys), path)
        }
        let schema = PerformanceOutputSchema.schema
        check(encoded, schema, "root")
        let section = schema["properties"]?["sections"]?["items"]
        check(encoded["sections"]?.arrayValue?.first, section, "section")
        check(encoded["sections"]?.arrayValue?.first?["items"]?.arrayValue?.first,
              section?["properties"]?["items"]?["items"], "item")
        check(encoded["missingEvidence"]?.arrayValue?.first,
              schema["properties"]?["missingEvidence"]?["items"], "missing")
    }

    // MARK: - 버리지 않고 정리

    func testUnsupportedProjectLinkIsRemovedInsteadOfDiscardingTheDraft() async throws {
        let provider = ScriptedProvider()
        let env = try environment(provider)
        let task = try env.tasks.createTask(title: "공통 인증 전환", initialStatus: .inProgress, workDate: day(5),
                                            projectNames: ["결제", "주문"])
        let activity = try env.tasks.addActivity(taskId: task.id, body: "결제 서비스에 적용", workDate: day(6))
        let project = try XCTUnwrap(env.repo.taskProjects(taskId: task.id).first).projectId
        let item = PerformanceItem(itemId: "same", taskIds: [task.id], projectIds: [project], kind: .activity,
                                   text: "결제 서비스에 적용했다.", evidenceIds: ["activity:\(activity.id)"])
        provider.outputs = [try StableJSON.string(PerformanceDraft(periodType: .weekly, title: "주간", sections: [
            PerformanceSection(heading: "결제", projectIds: [project], items: [item, item])]))]

        let result = try await env.reports.generatePerformance(periodType: .weekly, containing: day(6),
                                                               mode: .userRequested, useAI: true)
        XCTAssertFalse(result.usedFallback)
        XCTAssertEqual(provider.runCount, 1)
        guard case .created(let version) = result.outcome else { return XCTFail("\(result.outcome)") }
        XCTAssertTrue(version.warnings.contains { $0.contains("프로젝트 연결 2건을 제외") })
        let saved = try StableJSON.decode(PerformanceDraft.self, from: try XCTUnwrap(version.structuredJSON))
        XCTAssertTrue(saved.sections[0].items.allSatisfy { $0.projectIds.isEmpty })
        XCTAssertEqual(saved.sections[0].items.map(\.itemId), ["same", "same-2"])
    }

    func testHeldTaskMayDescribeAFinishedPartWhenItsStatusIsStated() {
        let held = FactTask(id: "t1", title: "완료 화면 이전", trackingMode: .shared, statusAtStart: nil,
                            statusAtCutoff: .onHold, projectIds: [], projectStatuses: [:], dueOn: nil, firstStartedOn: nil,
                            completionDatesInRange: [], reopenedInRange: false, eventsInRange: [], checklist: [],
                            activitySourceIds: [])
        let facts = ReportFacts(family: .performance, periodType: .weekly, locale: "ko-KR", timezone: "Asia/Seoul",
                                generatedAt: now, range: DateRange(start: day(5), endExclusive: day(12)), statusCutoff: now,
                                knownAt: now, projects: [], tasks: [held], sources: [], memoLinksAccepted: [],
                                metrics: ReportMetrics())
        func severity(_ text: String) -> ValidationSeverity? {
            let draft = PerformanceDraft(periodType: .weekly, title: "x", sections: [PerformanceSection(
                heading: "h", projectIds: [], items: [PerformanceItem(itemId: "i", taskIds: ["t1"], projectIds: [],
                                                                      kind: .state, text: text, evidenceIds: [])])])
            return PerformanceValidator.validate(draft, facts: facts)
                .first { $0.code == "status_misrepresented" }?.severity
        }
        XCTAssertEqual(severity("보류되었고, 이전 대상 문서 목록만 정리 완료됨"), .warning)
        XCTAssertEqual(severity("작업을 모두 완료했다"), .error)
        // 제목에 있는 낱말은 상태 주장도, 실제 상태를 밝힌 것도 아니다.
        XCTAssertNil(severity("완료 화면 이전: 담당 부서 일정으로 보류"))
    }

    func testItemsNameTheirTaskAndDatesAreNotReadAsAmounts() {
        let task = FactTask(id: "t1", title: "정산 배치 안정화", trackingMode: .shared, statusAtStart: nil,
                            statusAtCutoff: .inProgress, projectIds: [], projectStatuses: [:], dueOn: nil, firstStartedOn: nil,
                            completionDatesInRange: [], reopenedInRange: false, eventsInRange: [], checklist: [],
                            activitySourceIds: [])
        let facts = ReportFacts(family: .performance, periodType: .weekly, locale: "ko-KR", timezone: "Asia/Seoul",
                                generatedAt: now, range: DateRange(start: day(5), endExclusive: day(12)), statusCutoff: now,
                                knownAt: now, projects: [], tasks: [task], sources: [], memoLinksAccepted: [],
                                metrics: ReportMetrics())
        func result(_ text: String) -> (String, [String]) {
            let draft = PerformanceValidator.normalized(PerformanceDraft(periodType: .weekly, title: "x", sections: [
                PerformanceSection(heading: "결제", projectIds: [], items: [PerformanceItem(
                    itemId: "i", taskIds: ["t1"], projectIds: [], kind: .state, text: text, evidenceIds: [])])]), facts: facts)
            return (draft.sections[0].items[0].text,
                    PerformanceValidator.validate(draft, facts: facts).filter { $0.code == "unverified_number" }.map(\.message))
        }
        XCTAssertEqual(result("기준 시점 상태는 진행 중임").0, "정산 배치 안정화 — 기준 시점 상태는 진행 중임")
        XCTAssertEqual(result("정산 배치의 오류를 줄였다").0, "정산 배치의 오류를 줄였다")
        XCTAssertEqual(result("2026-10-07 원인 조사, 3분기 계획, 2 배포").1, [])
        XCTAssertEqual(result("비용 500원, 처리 12분, 10명").1.count, 3)
        XCTAssertEqual(result("10-12% 감소").1.count, 1)
    }

    // MARK: - 재요청

    func testInvalidOutputIsRepairedOnceAndReused() async throws {
        let provider = ScriptedProvider()
        let env = try environment(provider)
        _ = try env.tasks.captureMemo(body: "배포 절차 정리", workDate: day(5))
        let service = try XCTUnwrap(env.groundedAnswers)
        let good = #"{"schemaVersion":1,"jobType":"grounded_answer","paragraphs":[{"text":"정리했다.","evidenceIds":[]}],"missingEvidence":[],"warnings":[]}"#
        provider.outputs = [#"{"schemaVersion":1,"jobType":"grounded_answer","answer":"x"}"#, good]

        let answer = try await service.answer(question: "배포", scope: GroundedAnswerScope())
        XCTAssertEqual(answer.paragraphs.map(\.text), ["정리했다."])
        XCTAssertEqual(provider.runCount, 2)
        let repair = try XCTUnwrap(provider.inputs.last)
        XCTAssertTrue(repair.payloadJSON.contains("필수 필드가 없습니다: missingEvidence") || repair.payloadJSON.contains("필수 필드가 없습니다: paragraphs"))
        XCTAssertTrue(repair.payloadJSON.contains("previousOutput"))

        _ = try await service.answer(question: "배포", scope: GroundedAnswerScope())
        XCTAssertEqual(provider.runCount, 2, "고친 결과를 다시 쓴다")
    }

    func testStillInvalidOutputIsNotCachedAsSuccess() async throws {
        let provider = ScriptedProvider()
        let env = try environment(provider)
        _ = try env.tasks.captureMemo(body: "배포 절차 정리", workDate: day(5))
        let service = try XCTUnwrap(env.groundedAnswers)
        provider.outputs = [#"{"answer":"x"}"#, #"{"answer":"y"}"#]
        let failed = try await service.answer(question: "배포", scope: GroundedAnswerScope())
        XCTAssertTrue(failed.paragraphs.isEmpty)
        XCTAssertEqual(provider.runCount, 2, "수정 재요청은 한 번뿐이다")
        XCTAssertTrue(try env.repo.aiJobs(status: .succeeded).isEmpty)
        XCTAssertTrue(try env.repo.aiJobs(status: .failed).allSatisfy { $0.resultJSON == nil && $0.lastErrorClass == .outputInvalid })

        provider.outputs = [#"{"schemaVersion":1,"jobType":"grounded_answer","paragraphs":[{"text":"이번엔 정상","evidenceIds":[]}],"missingEvidence":[],"warnings":[]}"#]
        let retried = try await service.answer(question: "배포", scope: GroundedAnswerScope(), retryExhausted: true)
        XCTAssertEqual(retried.paragraphs.map(\.text), ["이번엔 정상"])
    }

    @MainActor func testMemoSuggestionWorksAgainAfterRepeatedFailuresAndExplainsTheCause() async throws {
        let provider = MockAIProvider(responses: [.memoTaskSuggestions:
            #"{"schemaVersion":1,"jobType":"memo_task_suggestions","suggestions":[]}"#])
        let env = try environment(provider)
        _ = try env.tasks.createTask(title: "관련 업무")
        let memo = try env.tasks.captureMemo(body: "논의")
        let model = MemoDetailModel(environment: env); model.load(id: memo.id)
        provider.failure = AIProviderError(.rateLimited, "fixture")
        for _ in 0..<4 { await model.suggest() }
        XCTAssertEqual(provider.runCount, 4)
        XCTAssertTrue(try XCTUnwrap(model.message).contains("잔액이 부족"))
        provider.failure = nil
        await model.suggest()
        XCTAssertEqual(model.message, "새로운 연결 제안이 없습니다.")
    }

    // MARK: - ID 옮겨 적기

    func testMistypedIdentifierIsCorrectedOnlyWhenOneInputIDIsClose() {
        let a = "d53651f0-f6b1-482f-b3a3-29d76cd0ca2a", b = "357c9fd4-1426-4487-9625-5d3a2eef2a66"
        let input = #"{"projects":["\#(a)","\#(b)"]}"#
        func fix(_ value: String) -> String { AIIdentifierCorrection.corrected(#"["activity:\#(value)","\#(b)"]"#, input: input) }
        let expected = #"["activity:\#(a)","\#(b)"]"#
        XCTAssertEqual(fix("d53651f0-f6b1-482f-b3a3-29d76cd0ca2b"), expected)
        XCTAssertEqual(fix("d53651f0-f6b1-482f-b3a3-29d76cd0ca2"), expected)
        XCTAssertEqual(fix(a.uppercased()), expected)
        XCTAssertEqual(fix("d53651f0-b1f6-482f-b3a3-29d76cd0ca2a"), expected)
        let invented = "11111111-2222-3333-4444-555555555555"
        XCTAssertTrue(fix(invented).contains(invented))
        let close = #"["d53651f0-f6b1-482f-b3a3-29d76cd0ca2a","d53651f0-f6b1-482f-b3a3-29d76cd0ca2c"]"#
        let ambiguous = "d53651f0-f6b1-482f-b3a3-29d76cd0ca2b"
        XCTAssertEqual(AIIdentifierCorrection.corrected(ambiguous, input: close), ambiguous)
    }

    // MARK: - 회의 인용

    func testMeetingQuoteWithDifferentSpacingIsAlignedButWrongSourceIsNot() {
        let source = MeetingSummarySource(id: "s1", kind: .transcript, text: "그럼 회원은\n11월로 미루는 걸로 하죠.", sourceRevision: 1)
        func aligned(_ id: String, _ quote: String) -> MeetingCitation {
            let item = MeetingSummaryItem(text: "x", citations: [MeetingCitation(sourceID: id, quote: quote)])
            return MeetingSummaryContract.aligningCitations(
                MeetingSummaryOutput(summary: [item], decisions: [], actionItems: [], openQuestions: []),
                sources: [source]).summary[0].citations[0]
        }
        XCTAssertEqual(aligned("s1", "회원은 11월로 미루는 걸로 하죠.").quote, "회원은\n11월로 미루는 걸로 하죠.")
        XCTAssertEqual(aligned("s1", "회원은 12월로 미루는 걸로 하죠.").quote, "회원은 12월로 미루는 걸로 하죠.")
        XCTAssertEqual(aligned("other", "회원은 11월로 미루는 걸로 하죠."),
                       MeetingCitation(sourceID: "other", quote: "회원은 11월로 미루는 걸로 하죠."))
    }

    // MARK: - 질문 해석

    func testQuestionParsing() {
        func parse(_ text: String) -> GroundedQuestion { GroundedQuestion(text, today: monday, calendar: calendar) }
        XCTAssertEqual(parse("보류된 업무는 뭐가 있어?").statuses, [.onHold])
        XCTAssertEqual(parse("인증 라이브러리 전환은 어디까지 진행됐나요?").terms.prefix(3), ["인증", "라이브러리", "전환"])
        XCTAssertEqual(parse("지난주에 한 일 알려줘").range, DateRange(start: day(5), endExclusive: day(12)))
        XCTAssertEqual(parse("지난달 배포").range, DateRange(start: WorkDate("2026-09-01")!, endExclusive: day(1)))
        XCTAssertEqual(parse("10월 8일에 뭐 했지?").range, DateRange(start: day(8), endExclusive: day(9)))
        XCTAssertEqual(parse("10월 8일에 뭐 했지?").terms, [])
        XCTAssertEqual(parse("12월 배포").range?.start, WorkDate("2025-12-01"))
        XCTAssertNil(parse("13월 배포").range)
        XCTAssertEqual(parse("최근 7일 배포").range, DateRange(start: day(6), endExclusive: day(13)))
        XCTAssertTrue(parse("이번 주 마감인 업무").asksDueDate)
        XCTAssertEqual(parse("정리").terms, ["정리"])
        XCTAssertEqual(parse("회의에서").terms, ["회의"])
    }

    // MARK: - 근거 찾기

    func testAnswersFindRecordsByStatusPeriodAndParticlesWithinScope() async throws {
        let env = try environment(MockAIProvider())
        let held = try env.tasks.createTask(title: "위키 이전", initialStatus: .inProgress, workDate: day(1), projectNames: ["플랫폼"])
        _ = try env.tasks.changeTaskStatus(taskId: held.id, kind: .paused, workDate: day(6))
        let reason = try env.tasks.addActivity(taskId: held.id, body: "담당 부서 일정 문제", workDate: day(6))
        let auth = try env.tasks.createTask(title: "인증 전환", initialStatus: .inProgress, workDate: day(1), dueOn: day(23), projectNames: ["결제"])
        let long = String(repeating: "가나다 ", count: 60) + "통합 테스트 실패"
        let applied = try env.tasks.addActivity(taskId: auth.id, body: long, workDate: day(8))
        let old = try env.tasks.captureMemo(body: "예전 메모", workDate: WorkDate("2026-08-01")!)
        let service = try XCTUnwrap(env.groundedAnswers)
        func ids(_ question: String, _ scope: GroundedAnswerScope = GroundedAnswerScope()) throws -> [String] {
            try service.collectEvidence(question: question, scope: scope).map(\.id)
        }

        XCTAssertEqual(try ids("보류된 업무는 뭐가 있어?"), ["task:\(held.id)", "activity:\(reason.id)"])
        XCTAssertEqual(Set(try ids("인증은 어디까지 진행됐나요?")), ["task:\(auth.id)", "activity:\(applied.id)"])
        let lastWeek = try ids("지난주에 한 일 알려줘")
        XCTAssertTrue(Set(lastWeek).isSuperset(of: ["activity:\(reason.id)", "activity:\(applied.id)", "task:\(held.id)"]))
        XCTAssertFalse(lastWeek.contains("memo:\(old.id)"))
        XCTAssertEqual(try ids("이번 주 마감인 업무"), ["task:\(auth.id)"])

        // 사용자가 고른 필터는 질문 내용으로 넓히지 않는다.
        let payment = try XCTUnwrap(env.repo.taskProjects(taskId: auth.id).first).projectId
        XCTAssertTrue(try ids("보류된 업무", GroundedAnswerScope(projectIds: [payment])).isEmpty)
        XCTAssertTrue(try ids("보류된 업무", GroundedAnswerScope(types: [.memo])).isEmpty)
        XCTAssertTrue(try ids("지난주에 한 일", GroundedAnswerScope(range: DateRange(start: day(20), endExclusive: day(21)))).isEmpty)

        // 120자 조각이 아니라 원문과 업무 상태를 보내고, 기준 날짜를 함께 보낸다.
        let payload = try service.buildPayload(question: "인증", evidence: service.collectEvidence(question: "인증", scope: GroundedAnswerScope()))
        XCTAssertTrue(payload.contains("통합 테스트 실패"))
        XCTAssertTrue(payload.contains("마감일: 2026-10-23"))
        XCTAssertTrue(payload.contains(#""today":"2026-10-12""#))
    }

    func testLocalOnlyTasksStayOutOfStatusEvidence() throws {
        let env = try environment(MockAIProvider())
        let task = try env.tasks.createTask(title: "비공개 업무")
        XCTAssertFalse(try XCTUnwrap(env.groundedAnswers).collectEvidence(question: "예정된 업무 알려줘", scope: GroundedAnswerScope()).isEmpty)
        let meeting = try MeetingService(repo: env.repo).create(title: "비공개", notes: "메모", localOnly: true)
        _ = try MeetingTaskService(repo: env.repo).confirm(meetingID: meeting.id, expectedRevision: meeting.revision,
            actionKey: "k", title: task.title, quote: "메모", existingTaskID: task.id)
        XCTAssertTrue(try XCTUnwrap(env.groundedAnswers).collectEvidence(question: "예정된 업무 알려줘", scope: GroundedAnswerScope()).isEmpty)
    }
}

private final class ScriptedProvider: AIProvider, @unchecked Sendable {
    var outputs: [String] = []
    private(set) var inputs: [AIJobInput] = []
    var runCount: Int { inputs.count }
    func checkCapabilities() async -> AICapabilities { AICapabilities(installed: true, protocolCompatible: true) }
    func getAccountStatus() async throws -> AIAccountState { .loggedIn(accountType: "fake", email: nil, planType: nil) }
    func beginOfficialLogin() async throws -> URL? { nil }
    func listAvailableSkills() async throws -> [DiscoveredSkill] { [] }
    func run(_ input: AIJobInput) async throws -> AIJobOutput {
        inputs.append(input)
        guard !outputs.isEmpty else { throw AIProviderError(.unknown, "scripted output exhausted") }
        return AIJobOutput(rawJSON: outputs.removeFirst())
    }
    func cancel(jobId: String) async {}
}
