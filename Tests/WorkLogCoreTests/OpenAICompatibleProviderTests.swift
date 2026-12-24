import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import WorkLogCore

final class OpenAICompatibleProviderTests: XCTestCase {
    private let input = AIJobInput(jobId: "fake-job", jobType: .queryPlan,
                                   instructions: "Return the requested plan.", payloadJSON: #"{"question":"fake question"}"#)
    private func response(content: String = #"{"query":"fixture"}"#, finish: String = "stop") throws -> ChatGPTHTTPResponse {
        ChatGPTHTTPResponse(status: 200, body: try JSONEncoder().encode(JSONValue.object([
            "id": .string("fixture-response"), "model": .string("fixture-model"),
            "choices": .array([.object(["finish_reason": .string(finish),
                                        "message": .object(["content": .string(content)])])])
        ])))
    }
    func testDeepSeekRequestUsesSavedEndpointKeyAndJSONContractWithoutTools() async throws {
        let settings = AIConnectionSettings(kind: .openAICompatible, baseURL: "https://api.deepseek.com/v1", model: "fixture-model")
        let credentials = FakeServiceCredentials()
        try credentials.write("fake-key", account: settings.credentialAccount())
        let transport = FakeCompatibleTransport(responses: [try response()])
        let provider = OpenAICompatibleProvider(settings: settings, credentials: credentials, transport: transport)
        let result = try await provider.run(input)
        XCTAssertEqual(credentials.interactionPolicies, [false], "Scheduled AI work must not open Keychain authentication UI")
        XCTAssertEqual(result.rawJSON, #"{"query":"fixture"}"#)
        XCTAssertEqual(result.providerRef, "fixture-response")
        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fake-key")
        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body["model"]?.stringValue, "fixture-model")
        XCTAssertEqual(body["response_format"]?["type"]?.stringValue, "json_object")
        XCTAssertEqual(body["messages"]?.arrayValue?.last?["content"]?.stringValue, input.payloadJSON)
        XCTAssertTrue(body["messages"]?.arrayValue?.first?["content"]?.stringValue?.contains("JSON") == true)
        XCTAssertNil(body["tools"])
        XCTAssertEqual(body["reasoning_effort"]?.stringValue, "low", "간단한 작업까지 기본값(high)으로 오래 추론하지 않는다")
        XCTAssertEqual(body["max_tokens"], .number(131_072), "기본 한도에서는 긴 보고서 JSON이 잘린다")
    }
    func testOutputLimitIsOnlySentToDeepSeek() async throws {
        let settings = AIConnectionSettings(kind: .openAICompatible, baseURL: "https://ai.example.test/v1", model: "fixture-model")
        let credentials = FakeServiceCredentials()
        try credentials.write("fake-key", account: settings.credentialAccount())
        let transport = FakeCompatibleTransport(responses: [try response()])
        _ = try await OpenAICompatibleProvider(settings: settings, credentials: credentials, transport: transport).run(input)
        let requests = await transport.requests
        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(requests.first?.httpBody))
        XCTAssertNil(body["max_tokens"], "다른 서버는 자기 한도보다 큰 값을 거절한다")
        XCTAssertNil(body["reasoning_effort"])
    }
    private func bodies(_ transport: FakeCompatibleTransport) async throws -> [JSONValue] {
        try await transport.requests.map { try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap($0.httpBody)) }
    }
    func testDeepSeekEffortFollowsTheTaskUnlessTheUserChoseOne() async throws {
        let settings = AIConnectionSettings(kind: .openAICompatible)
        let credentials = FakeServiceCredentials()
        try credentials.write("fake-key", account: settings.credentialAccount())
        for (job, saved, expected) in [(AIJobType.performanceReport, nil, "high"), (.submissionWeekly, nil, "high"),
                                       (.memoTaskSuggestions, nil, "low"), (.memoTaskSuggestions, "max", "max"),
                                       (.performanceReport, "none", "none")] as [(AIJobType, String?, String)] {
            let transport = FakeCompatibleTransport(responses: [try response()])
            let provider = OpenAICompatibleProvider(settings: settings, credentials: credentials, transport: transport,
                                                    profileResolver: { _ in AITaskProfile(effort: saved) })
            var request = input; request.jobType = job
            _ = try await provider.run(request)
            let sent = try await bodies(transport)
            XCTAssertEqual(sent.first?["reasoning_effort"]?.stringValue, expected, "\(job)")
        }
    }
    func testCutOffAnswerFromAHostedDeepSeekModelIsAskedOnceWithALargerLimit() async throws {
        func run(model: String, _ responses: [ChatGPTHTTPResponse]) async throws -> (Result<AIJobOutput, Error>, [JSONValue]) {
            let settings = AIConnectionSettings(kind: .openAICompatible, baseURL: "https://ai.example.test/v1", model: model)
            let credentials = FakeServiceCredentials()
            try credentials.write("fake-key", account: settings.credentialAccount())
            let transport = FakeCompatibleTransport(responses: responses)
            let provider = OpenAICompatibleProvider(settings: settings, credentials: credentials, transport: transport, retryDelays: [0, 0])
            let result: Result<AIJobOutput, Error>
            do { result = .success(try await provider.run(input)) } catch { result = .failure(error) }
            return (result, try await bodies(transport))
        }
        let cut = try response(content: "{", finish: "length")
        let recovered = try await run(model: "deepseek-ai/DeepSeek-V4", [cut, try response()])
        XCTAssertEqual(try recovered.0.get().rawJSON, #"{"query":"fixture"}"#)
        XCTAssertEqual(recovered.1.map { $0["max_tokens"] }, [nil, .number(65_536)])
        let refused = try await run(model: "deepseek-chat", [cut, ChatGPTHTTPResponse(status: 400, body: Data())])
        XCTAssertThrowsError(try refused.0.get()) { XCTAssertEqual(($0 as? AIProviderError)?.errorClass, .outputInvalid) }
        let other = try await run(model: "other-model", [cut, try response()])
        XCTAssertThrowsError(try other.0.get())
        XCTAssertEqual(other.1.count, 1)
    }
    func testDroppedConnectionIsRetriedButTimeoutIsNot() async throws {
        func run(_ failure: AIErrorClass) async throws -> (Result<AIJobOutput, Error>, Int) {
            let settings = AIConnectionSettings(kind: .openAICompatible)
            let credentials = FakeServiceCredentials()
            try credentials.write("fake-key", account: settings.credentialAccount())
            let transport = FakeCompatibleTransport(responses: [try response()], failures: [AIProviderError(failure, "fixture")])
            let provider = OpenAICompatibleProvider(settings: settings, credentials: credentials, transport: transport, retryDelays: [0, 0])
            let result: Result<AIJobOutput, Error>
            do { result = .success(try await provider.run(input)) } catch { result = .failure(error) }
            return (result, await transport.requests.count)
        }
        let dropped = try await run(.network)
        XCTAssertNoThrow(try dropped.0.get()); XCTAssertEqual(dropped.1, 2)
        let timedOut = try await run(.timeout)
        XCTAssertThrowsError(try timedOut.0.get()); XCTAssertEqual(timedOut.1, 1)
    }
    func testKeepAliveBlankLinesAndInlineReasoningDoNotBreakTheAnswer() async throws {
        let settings = AIConnectionSettings(kind: .openAICompatible)
        let credentials = FakeServiceCredentials()
        try credentials.write("fake-key", account: settings.credentialAccount())
        var padded = try response(content: "<think>{중간 생각}</think>\n```json\n{\"query\":\"fixture\"}\n```")
        padded.body = Data("\n\n\n".utf8) + padded.body
        let provider = OpenAICompatibleProvider(settings: settings, credentials: credentials,
                                                transport: FakeCompatibleTransport(responses: [padded]))
        let output = try await provider.run(input)
        XCTAssertEqual(output.rawJSON, #"{"query":"fixture"}"#)
    }
    func testIncompleteOrNonJSONOutputIsRejected() async throws {
        for response in [try response(finish: "length"), try response(content: "not JSON"), try response(content: "[]")] {
            let settings = AIConnectionSettings(kind: .openAICompatible)
            let credentials = FakeServiceCredentials()
            try credentials.write("fake-key", account: settings.credentialAccount())
            let provider = OpenAICompatibleProvider(settings: settings, credentials: credentials,
                transport: FakeCompatibleTransport(responses: [response]))
            do { _ = try await provider.run(input); XCTFail("Incomplete output must fail") }
            catch let error as AIProviderError { XCTAssertEqual(error.errorClass, .outputInvalid) }
        }
    }
    func testTransientFailureAndBlankJSONModeOutputAreRetriedButQuotaIsNot() async throws {
        func run(_ responses: [ChatGPTHTTPResponse]) async throws -> (Result<AIJobOutput, Error>, Int) {
            let settings = AIConnectionSettings(kind: .openAICompatible)
            let credentials = FakeServiceCredentials()
            try credentials.write("fake-key", account: settings.credentialAccount())
            let transport = FakeCompatibleTransport(responses: responses)
            let provider = OpenAICompatibleProvider(settings: settings, credentials: credentials, transport: transport,
                                                    retryDelays: [0, 0])
            let result: Result<AIJobOutput, Error>
            do { result = .success(try await provider.run(input)) } catch { result = .failure(error) }
            return (result, await transport.requests.count)
        }
        func failed(_ status: Int) -> ChatGPTHTTPResponse { ChatGPTHTTPResponse(status: status, body: Data()) }

        let recovered = try await run([failed(503), try response(content: "  \n "), try response()])
        XCTAssertEqual(try recovered.0.get().rawJSON, #"{"query":"fixture"}"#)
        XCTAssertEqual(recovered.1, 3)
        let exhausted = try await run([failed(502), failed(503), failed(504), try response()])
        XCTAssertThrowsError(try exhausted.0.get()) { XCTAssertEqual(($0 as? AIProviderError)?.errorClass, .network) }
        XCTAssertEqual(exhausted.1, 3)
        for reason in ["insufficient_system_resource", "aborted"] {
            let interrupted = try await run([try response(content: "", finish: reason), try response()])
            XCTAssertEqual(try interrupted.0.get().rawJSON, #"{"query":"fixture"}"#)
            XCTAssertEqual(interrupted.1, 2, "\(reason)는 일시적인 중단이다")
        }
        for status in [401, 402, 429] {
            let result = try await run([failed(status), try response()])
            XCTAssertThrowsError(try result.0.get())
            XCTAssertEqual(result.1, 1, "\(status)는 다시 보내지 않는다")
        }
        let fenced = try await run([try response(content: "```json\n{\"query\":\"fixture\"}\n```")])
        XCTAssertEqual(try fenced.0.get().rawJSON, #"{"query":"fixture"}"#)
    }
    func testSubmissionIncludesSchemaAndExplicitModelWithoutDiscovery() async throws {
        let settings = AIConnectionSettings(kind: .openAICompatible)
        let credentials = FakeServiceCredentials()
        try credentials.write("fake-key", account: settings.credentialAccount())
        let transport = FakeCompatibleTransport(responses: [try response()])
        let provider = OpenAICompatibleProvider(settings: settings, credentials: credentials, transport: transport,
            profileResolver: { _ in AITaskProfile(model: "private-model") })
        var weekly = input; weekly.jobType = .submissionWeekly
        _ = try await provider.run(weekly)
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 1, "Compatible APIs may not implement /models")
        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(requests.first?.httpBody))
        XCTAssertEqual(body["model"]?.stringValue, "private-model")
        XCTAssertTrue(body["messages"]?.arrayValue?.first?["content"]?.stringValue?.contains("JSON output schema:") == true)
    }
    func testEndpointChangeNeverUsesAnotherHostsCredential() async throws {
        let original = AIConnectionSettings(kind: .openAICompatible)
        var changed = original; changed.baseURL = "https://other.example.invalid/v1"
        let credentials = FakeServiceCredentials()
        try credentials.write("fake-key", account: original.credentialAccount())
        let transport = FakeCompatibleTransport(responses: [try response()])
        let provider = OpenAICompatibleProvider(settings: changed, credentials: credentials, transport: transport)
        do { _ = try await provider.run(input); XCTFail("Key is scoped to endpoint") }
        catch let error as AIProviderError { XCTAssertEqual(error.errorClass, .notLoggedIn) }
        let requests = await transport.requests
        XCTAssertTrue(requests.isEmpty)
    }
    func testQuotaAndAuthErrorsAreDistinctAndNeverEchoResponseBody() async throws {
        for (status, expected) in [(401, AIErrorClass.notLoggedIn), (402, .rateLimited), (429, .rateLimited), (403, .policyRestricted)] {
            let error = OpenAICompatibleProvider.responseError(ChatGPTHTTPResponse(status: status,
                body: Data(#"{"error":{"message":"fake-private-value"}}"#.utf8)))
            XCTAssertEqual(error.errorClass, expected)
            XCTAssertFalse(error.message.contains("fake-private-value"))
        }
    }
    func testModelDiscoveryUsesStandardDataAndDeduplicates() async throws {
        let settings = AIConnectionSettings(kind: .openAICompatible, model: "fixture")
        let credentials = FakeServiceCredentials()
        try credentials.write("fake-key", account: settings.credentialAccount())
        let transport = FakeCompatibleTransport(responses: [ChatGPTHTTPResponse(status: 200,
            body: Data(#"{"data":[{"id":"fixture"},{"id":"fixture"},{"id":"second"}]}"#.utf8))])
        let provider = OpenAICompatibleProvider(settings: settings, credentials: credentials, transport: transport)
        let models = try await provider.listAvailableModels()
        XCTAssertEqual(credentials.interactionPolicies, [true], "Explicit model lookup can authorize an existing Keychain item")
        XCTAssertEqual(models.map(\.id), ["fixture", "second"])
        XCTAssertEqual(models.first?.isDefault, true)
        XCTAssertEqual(models.first?.supportedEfforts, [])
    }
    func testModelDiscoveryReadsEffortsThatHostingServersAdd() async throws {
        let settings = AIConnectionSettings(kind: .openAICompatible, baseURL: "https://ai.example.test/v1", model: "a")
        let credentials = FakeServiceCredentials()
        try credentials.write("fake-key", account: settings.credentialAccount())
        let transport = FakeCompatibleTransport(responses: [ChatGPTHTTPResponse(status: 200, body: Data(#"""
            {"data":[{"id":"a","capabilities":{"supported_reasoning_efforts":["none","low","high"]}},
                     {"id":"b","reasoning":{"default_effort":"none","disable":{"reasoning_effort":"none"},"supported_efforts":["low","high","max"]}},
                     {"id":"c","reasoning":true,"capabilities":["chat"]}]}
            """#.utf8))])
        let models = try await OpenAICompatibleProvider(settings: settings, credentials: credentials, transport: transport).listAvailableModels()
        XCTAssertEqual(models.map(\.supportedEfforts), [["none", "low", "high"], ["none", "low", "high", "max"], []])
        XCTAssertEqual(models.map(\.defaultEffort), [nil, "none", nil])
    }
}

final class FakeServiceCredentials: ServiceCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    private(set) var reads = 0
    private(set) var interactionPolicies: [Bool] = []
    func read(account: String, allowAuthenticationUI: Bool) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        reads += 1; interactionPolicies.append(allowAuthenticationUI); return values[account]
    }
    func read(account: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }; reads += 1; return values[account]
    }
    func write(_ credential: String, account: String) throws {
        lock.lock(); defer { lock.unlock() }; values[account] = credential
    }
    func delete(account: String) throws {
        lock.lock(); defer { lock.unlock() }; values.removeValue(forKey: account)
    }
}
private actor FakeCompatibleTransport: ChatGPTHTTPTransport {
    var responses: [ChatGPTHTTPResponse]
    private(set) var requests: [URLRequest] = []
    private var failures: [AIProviderError]
    init(responses: [ChatGPTHTTPResponse], failures: [AIProviderError] = []) { self.responses = responses; self.failures = failures }
    func send(_ request: URLRequest) async throws -> ChatGPTHTTPResponse {
        requests.append(request)
        if !failures.isEmpty { throw failures.removeFirst() }
        guard !responses.isEmpty else { throw AIProviderError(.network, "fixture exhausted") }
        return responses.removeFirst()
    }
}
