import Foundation
import XCTest
@testable import WorkLogCore

/// AI 오류 분류·출력 검사·ID 보정의 경계값 회귀 테스트. 실제 네트워크·자격증명은 쓰지 않는다.
final class AIGuardAndClassifierEdgeTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_790_000_000)

    private func makeRequest(payload: String = #"{"query":"fixture"}"#) -> AIJobRequest {
        AIJobRequest(jobType: .groundedAnswer,
                     periodStart: WorkDate("2026-09-28"),
                     periodEndExclusive: WorkDate("2026-10-05"),
                     instructions: "P-00 fixture",
                     payloadJSON: payload,
                     templateVersionId: "tmpl-edge")
    }

    private func makeRunner(_ provider: AIProvider, maxAttempts: Int = 3) throws -> (AIJobRunner, WorkRepository) {
        let repo = try WorkRepository.inMemory(clock: FixedClock(baseDate), ids: SequentialIDGenerator())
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wl-ai-edge-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let runner = AIJobRunner(repo: repo, provider: provider, stagingRoot: root, maxAttempts: maxAttempts)
        return (runner, repo)
    }

    // MARK: - 오류 분류

    func testClassifierHandlesHTTPStatusTimeoutNetworkAndUnknownBoundaries() throws {
        XCTAssertEqual(AIErrorClassifier.classifyMessage("HTTP 401 Unauthorized", code: nil), .notLoggedIn)
        XCTAssertEqual(AIErrorClassifier.classifyMessage("HTTP 403 Forbidden", code: nil), .policyRestricted)
        XCTAssertEqual(AIErrorClassifier.classifyMessage("HTTP 429 Too Many Requests", code: nil), .rateLimited)
        XCTAssertEqual(AIErrorClassifier.classifyMessage("request timed out", code: nil), .timeout)
        XCTAssertEqual(AIErrorClassifier.classifyMessage("connection reset by peer", code: nil), .network)
        XCTAssertEqual(AIErrorClassifier.classifyMessage("HTTP 418 I'm a teapot", code: nil), .unknown)

        // 겹치는 표현과 JSON-RPC 코드 우선순위
        XCTAssertEqual(AIErrorClassifier.classifyMessage("login expired", code: nil), .authExpired)
        XCTAssertEqual(AIErrorClassifier.classifyMessage("unauthorized", code: -32601), .protocolMismatch)
        XCTAssertEqual(AIErrorClassifier.classifyMessage("bad request", code: -32602), .protocolMismatch)

        // 5xx는 network로 분류하고, 5xx 범위 밖은 계약 불일치로 남긴다.
        for status in [500, 503, 599] {
            let error = OpenAICompatibleProvider.responseError(ChatGPTHTTPResponse(status: status, body: Data()))
            XCTAssertEqual(error.errorClass, .network, "\(status)")
            XCTAssertEqual(AIErrorClassifier.classify(error), .network, "\(status)")
        }
        for status in [499, 600] {
            XCTAssertEqual(OpenAICompatibleProvider.responseError(ChatGPTHTTPResponse(status: status, body: Data())).errorClass,
                           .protocolMismatch, "\(status)")
        }

        // 연결 종료·프로토콜 오류·디코딩 실패·모르는 오류
        XCTAssertEqual(AIErrorClassifier.classify(JSONRPCClientError.closed(.error("pipe broke"))), .network)
        XCTAssertEqual(AIErrorClassifier.classify(JSONRPCClientError.closed(.closedByClient)), .cancelled)
        XCTAssertEqual(AIErrorClassifier.classify(JSONRPCClientError.malformed("fixture")), .protocolMismatch)
        XCTAssertEqual(AIErrorClassifier.classify(EdgePlainError()), .unknown)
        XCTAssertThrowsError(try JSONDecoder().decode(EdgeContractFixture.self, from: Data("[]".utf8))) { error in
            XCTAssertEqual(AIErrorClassifier.classify(error), .protocolMismatch)
        }
    }

    func testRetryPolicyOnlyTreatsTransientServerStatusesAsRetryable() {
        func response(_ status: Int) -> ChatGPTHTTPResponse {
            ChatGPTHTTPResponse(status: status, body: Data())
        }
        for status in [500, 502, 503, 504] {
            XCTAssertTrue(OpenAICompatibleProvider.isTransient(response(status)), "\(status)")
        }
        for status in [403, 429, 501, 505] {
            XCTAssertFalse(OpenAICompatibleProvider.isTransient(response(status)), "\(status)")
        }
    }

    func testTimeoutAttemptsStopAtLimitAndExplicitRetryRecovers() async throws {
        let provider = EdgeScriptedProvider()
        let (runner, _) = try makeRunner(provider, maxAttempts: 2)
        let request = makeRequest()
        provider.failure = AIProviderError(.timeout, "fixture timeout")

        let first = try await runner.submit(request)
        XCTAssertEqual(first.job.status, .failed)
        XCTAssertEqual(first.job.lastErrorClass, .timeout)
        XCTAssertEqual(first.job.attempts, 1)

        let second = try await runner.submit(request)
        XCTAssertEqual(second.job.id, first.job.id)
        XCTAssertEqual(second.job.attempts, 2)

        let blocked = try await runner.submit(request)
        XCTAssertTrue(blocked.retryLimitReached)
        XCTAssertEqual(provider.runCount, 2)

        provider.failure = nil
        provider.outputs = [#"{"ok":true}"#]
        let recovered = try await runner.submit(request, retryExhausted: true)
        XCTAssertEqual(recovered.job.id, first.job.id)
        XCTAssertEqual(recovered.job.status, .succeeded)
        XCTAssertEqual(recovered.job.attempts, 1)
        XCTAssertEqual(recovered.output?.rawJSON, #"{"ok":true}"#)
        XCTAssertEqual(provider.runCount, 3)

        XCTAssertEqual(AIJobRunner.status(for: AIProviderError(.network, "fixture")), .failed)
        XCTAssertEqual(AIJobRunner.status(for: AIProviderError(.unknown, "fixture")), .failed)
        XCTAssertEqual(AIJobRunner.errorClass(for: EdgePlainError()), .unknown)
    }

    // MARK: - 출력 검사·민감 마커

    func testOutputGuardBlocksNewCredentialShapesOnlyWhenMarkerIsPresent() {
        let guardInstance = AIOutputGuard()
        let context = "PR: access_token 갱신"
        // 입력에 있던 낱말은 통과하지만, 출력에 새로 붙은 인증 정보 모양은 차단한다.
        XCTAssertFalse(guardInstance.containsSensitiveContent("access_token 갱신", input: context))
        XCTAssertTrue(guardInstance.containsSensitiveContent(
            "access_token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.signature", input: context))
        XCTAssertTrue(guardInstance.containsSensitiveContent(
            "access_token sk-proj-abcdefghijklmnopqrstuvwx", input: context))
        XCTAssertTrue(guardInstance.containsSensitiveContent(
            "access_token ghp_abcdefghijklmnopqrstuvwxyz", input: context))
        XCTAssertTrue(guardInstance.containsSensitiveContent(
            "access_token https://user:pass@example.invalid/repo", input: context))
        XCTAssertTrue(guardInstance.containsSensitiveContent("access_token password=abcdef123456", input: context))
        // `password: 값` 할당은 6자부터, `sk-` 모양은 16자부터, 임의 긴 값은 40자부터 차단한다.
        XCTAssertFalse(guardInstance.containsSensitiveContent("access_token: abcde", input: context))
        XCTAssertTrue(guardInstance.containsSensitiveContent("access_token: abcdef", input: context))
        XCTAssertFalse(guardInstance.containsSensitiveContent("access_token sk-123456789012345", input: context))
        XCTAssertTrue(guardInstance.containsSensitiveContent("access_token sk-1234567890123456", input: context))
        let privateContext = "PRIVATE KEY 안내"
        XCTAssertFalse(guardInstance.containsSensitiveContent(
            privateContext + " " + String(repeating: "A", count: 39), input: privateContext))
        XCTAssertTrue(guardInstance.containsSensitiveContent(
            privateContext + " " + String(repeating: "A", count: 40), input: privateContext))
        XCTAssertTrue(guardInstance.containsSensitiveContent(
            "-----BEGIN PRIVATE KEY-----\nfixture\n-----END PRIVATE KEY-----"))
        // 마커가 없는 출력은 기본 규칙에서 차단하지 않는다.
        XCTAssertFalse(guardInstance.containsSensitiveContent("sk-proj-abcdefghijklmnopqrstuvwx"))
        XCTAssertFalse(guardInstance.containsSensitiveContent("Bearer abc", input: "PR: Bearer 지원"))
        XCTAssertTrue(guardInstance.containsSensitiveContent("Bearer 12345678", input: "PR: Bearer 지원"))
    }

    func testOutputGuardCustomRulesRespectCaseAndEmptyRuleBoundaries() {
        let guardInstance = AIOutputGuard(markers: ["SECRET-MARK", ""],
                                          blockedSubstrings: ["/private/vault", ""])
        XCTAssertTrue(guardInstance.containsSensitiveContent("pre secret-mark post", input: "clean"))
        XCTAssertFalse(guardInstance.containsSensitiveContent("secret-mark in input", input: "secret-mark in input"))
        // 마커는 대소문자 무시, 차단 부분 문자열은 대소문자를 구분한다.
        XCTAssertTrue(guardInstance.containsSensitiveContent("/private/vault", input: "/private/vault"))
        XCTAssertFalse(guardInstance.containsSensitiveContent("/PRIVATE/VAULT", input: ""))
    }

    func testEmptyOutputIsRepairedOnceAndRepairedResultIsStored() async throws {
        let provider = EdgeScriptedProvider(outputs: ["", #"{"ok":true}"#])
        let (runner, repo) = try makeRunner(provider)
        let request = makeRequest()

        let result = try await runner.submit(request) { output in
            output.rawJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? ["empty response"] : []
        }

        XCTAssertEqual(provider.runCount, 2)
        XCTAssertEqual(result.job.status, .succeeded)
        XCTAssertEqual(result.output?.rawJSON, #"{"ok":true}"#)
        let repairInput = try XCTUnwrap(provider.inputs.last)
        XCTAssertTrue(repairInput.payloadJSON.contains("previousOutput"))
        XCTAssertTrue(repairInput.payloadJSON.contains("problems"))
        XCTAssertTrue(repairInput.payloadJSON.contains("empty response"))
        let stored = try XCTUnwrap(try repo.aiJob(id: result.job.id))
        XCTAssertEqual(try StableJSON.decode(AIJobOutput.self, from: try XCTUnwrap(stored.resultJSON)).rawJSON,
                       #"{"ok":true}"#)
    }

    func testMalformedStructureIsReportedAndTriggersRepair() async throws {
        let provider = EdgeScriptedProvider(outputs: ["[]", #"{"items":[]}"#])
        let (runner, _) = try makeRunner(provider)
        let request = makeRequest()

        let result = try await runner.submit(request) { output in
            do {
                _ = try JSONDecoder().decode(EdgeContractFixture.self, from: Data(output.rawJSON.utf8))
                return []
            } catch {
                return [AIJobRunner.decodingProblem(error)]
            }
        }

        XCTAssertEqual(provider.runCount, 2)
        XCTAssertEqual(result.job.status, .succeeded)
        let repairInput = try XCTUnwrap(provider.inputs.last)
        XCTAssertTrue(repairInput.payloadJSON.contains("필드 형식이 계약과 다릅니다: 최상위 객체"))
    }

    func testSecretAppearingDuringRepairIsNotStored() async throws {
        let provider = EdgeScriptedProvider(outputs: ["{}", #"{"text":"-----BEGIN PRIVATE KEY-----\nfixture"}"#])
        let (runner, repo) = try makeRunner(provider)
        let request = makeRequest()

        _ = try await runner.submit(request) { output in
            output.rawJSON.contains(#""ok":true"#) ? [] : ["missing ok"]
        }

        XCTAssertEqual(provider.runCount, 2)
        XCTAssertTrue(try repo.aiJobs(status: .succeeded).isEmpty)
        let failed = try repo.aiJobs(status: .failed)
        XCTAssertEqual(failed.count, 2)
        XCTAssertTrue(failed.allSatisfy { $0.resultJSON == nil && $0.lastErrorClass == .outputInvalid })
    }

    func testRepairRequestRejectsNonObjectPayloadAndOversizedOutput() throws {
        let request = makeRequest()
        let atLimit = String(repeating: "a", count: 262_144)
        let overLimit = String(repeating: "a", count: 262_145)
        XCTAssertNotNil(try AIJobRunner.repairRequest(request, previous: AIJobOutput(rawJSON: atLimit), problems: ["p"]))
        XCTAssertNil(try AIJobRunner.repairRequest(request, previous: AIJobOutput(rawJSON: overLimit), problems: ["p"]))
        XCTAssertNil(try AIJobRunner.repairRequest(makeRequest(payload: "[\"fixture\"]"),
                                                    previous: AIJobOutput(rawJSON: "{}"), problems: ["p"]))

        let many = (0..<25).map { "p\($0)" + String(repeating: "x", count: 400) }
        let capped = try XCTUnwrap(try AIJobRunner.repairRequest(request, previous: AIJobOutput(rawJSON: "{}"), problems: many))
        let decoded = try JSONDecoder().decode(JSONValue.self, from: Data(capped.payloadJSON.utf8))
        XCTAssertEqual(decoded["problems"]?.arrayValue?.count, 20)
        XCTAssertEqual(decoded["problems"]?.arrayValue?.first?.stringValue?.count, 300)
    }

    func testDecodingProblemNamesOnlyFieldPathsAndKinds() {
        func problem(_ json: String) -> String {
            do {
                _ = try JSONDecoder().decode(EdgeContractFixture.self, from: Data(json.utf8))
                return "decoded"
            } catch {
                return AIJobRunner.decodingProblem(error)
            }
        }
        XCTAssertEqual(problem("{}"), "필수 필드가 없습니다: items")
        XCTAssertEqual(problem(#"{"items":[{}]}"#), "필수 필드가 없습니다: items.[0].name")
        XCTAssertEqual(problem(#"{"items":[{"name":1,"kind":"ok"}]}"#),
                       "필드 형식이 계약과 다릅니다: items.[0].name")
        XCTAssertEqual(problem(#"{"items":[{"name":"a","kind":"nope"}]}"#),
                       "허용되지 않은 값입니다: items.[0].kind")
        XCTAssertEqual(problem("[]"), "필드 형식이 계약과 다릅니다: 최상위 객체")
        XCTAssertEqual(AIJobRunner.decodingProblem(EdgePlainError()), "지정된 JSON 계약과 다릅니다.")
    }

    // MARK: - ID 보정

    func testIdentifierCorrectionPreservesValidPrefixedAndCaseVariants() {
        let known = "0f8e7d6c-5b4a-4938-8271-6a5b4c3d2e1f"
        let input = #"{"tasks":["\#(known)"],"projects":[]}"#

        let prefixed = "activity:\(known),task:\(known)"
        XCTAssertEqual(AIIdentifierCorrection.corrected(prefixed, input: input), prefixed)

        let upperInput = known.uppercased()
        XCTAssertEqual(AIIdentifierCorrection.corrected(known, input: upperInput), upperInput)

        let typo = mutate(known, at: [0, 2, 10, 12, 20])
        XCTAssertEqual(AIIdentifierCorrection.corrected("activity:\(typo)", input: input), "activity:\(known)")
        XCTAssertEqual(AIIdentifierCorrection.corrected("activity:\(typo.uppercased())", input: upperInput),
                       "activity:\(upperInput)")

        let repeated = "[\"\(typo)\",\"\(typo)\"]"
        XCTAssertEqual(AIIdentifierCorrection.corrected(repeated, input: input),
                       "[\"\(known)\",\"\(known)\"]")
    }

    func testIdentifierCorrectionRejectsFarMissingMalformedAndGluedIDs() {
        let known = "0f8e7d6c-5b4a-4938-8271-6a5b4c3d2e1f"
        let input = #"{"tasks":["\#(known)"]}"#
        let tooFar = mutate(known, at: [0, 2, 10, 12, 20, 24])
        XCTAssertEqual(AIIdentifierCorrection.corrected("activity:\(tooFar)", input: input), "activity:\(tooFar)")

        let glued = "id\(mutate(known, at: [0, 2, 10, 12, 20]))"
        XCTAssertEqual(AIIdentifierCorrection.corrected(glued, input: input), glued)

        let short = String(known.dropLast(2))
        XCTAssertEqual(AIIdentifierCorrection.corrected(short, input: input), short)

        let missing = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        XCTAssertEqual(AIIdentifierCorrection.corrected(missing, input: input), missing)
        XCTAssertEqual(AIIdentifierCorrection.corrected(missing, input: #"{"tasks":["not-an-id"]}"#), missing)
    }

    private func mutate(_ value: String, at indices: [Int]) -> String {
        var characters = Array(value)
        for index in indices {
            characters[index] = characters[index] == "0" ? "1" : "0"
        }
        return String(characters)
    }
}

private struct EdgePlainError: Error {}

private struct EdgeContractFixture: Decodable {
    struct Item: Decodable {
        enum Kind: String, Decodable { case ok }
        let name: String
        let kind: Kind
    }
    let items: [Item]
}

private final class EdgeScriptedProvider: AIProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var _outputs: [String]
    private var _inputs: [AIJobInput] = []
    private var _failure: AIProviderError?

    init(outputs: [String] = []) { _outputs = outputs }

    var outputs: [String] {
        get { lock.lock(); defer { lock.unlock() }; return _outputs }
        set { lock.lock(); _outputs = newValue; lock.unlock() }
    }
    var failure: AIProviderError? {
        get { lock.lock(); defer { lock.unlock() }; return _failure }
        set { lock.lock(); _failure = newValue; lock.unlock() }
    }
    var inputs: [AIJobInput] {
        lock.lock(); defer { lock.unlock() }; return _inputs
    }
    var runCount: Int {
        lock.lock(); defer { lock.unlock() }; return _inputs.count
    }

    func checkCapabilities() async -> AICapabilities { AICapabilities(installed: true, protocolCompatible: true) }
    func getAccountStatus() async throws -> AIAccountState { .loggedIn(accountType: "edge", email: nil, planType: nil) }
    func beginOfficialLogin() async throws -> URL? { nil }
    func listAvailableSkills() async throws -> [DiscoveredSkill] { [] }
    func cancel(jobId: String) async {}

    func run(_ input: AIJobInput) async throws -> AIJobOutput {
        let outcome: (AIProviderError?, String?)
        lock.lock()
        _inputs.append(input)
        outcome = (_failure, _outputs.isEmpty ? nil : _outputs.removeFirst())
        lock.unlock()
        if let failure = outcome.0 { throw failure }
        guard let raw = outcome.1 else { throw AIProviderError(.unknown, "scripted output exhausted") }
        return AIJobOutput(rawJSON: raw, model: nil, providerRef: nil)
    }
}
