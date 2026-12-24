import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Chat Completions adapter. Sends supplied text only; no model-controlled file or tool access.
public actor OpenAICompatibleProvider: AIProvider, AIModelCatalogProvider {
    private let settings: AIConnectionSettings
    private let credentials: any ServiceCredentialStore
    private let transport: any ChatGPTHTTPTransport
    private let blockedSkillPathPrefixes: [String]
    private let profileResolver: (@Sendable (AIJobType) throws -> AITaskProfile)?
    /// 일시적인 서버 오류·빈 응답을 다시 시도하기 전 대기 시간(초). 개수가 추가 시도 횟수다.
    private let retryDelays: [Double]
    private var jobs: [String: Task<AIJobOutput, Error>] = [:]

    /// DeepSeek may queue a request for 10 minutes, sending blank lines, before it starts to write a long answer.
    public static let totalTimeout: TimeInterval = 1_800

    public init(settings: AIConnectionSettings, credentials: any ServiceCredentialStore,
                transport: any ChatGPTHTTPTransport = ChatGPTURLSessionTransport(totalTimeout: OpenAICompatibleProvider.totalTimeout),
                blockedSkillPathPrefixes: [String] = [],
                profileResolver: (@Sendable (AIJobType) throws -> AITaskProfile)? = nil,
                retryDelays: [Double] = [2, 8]) {
        self.settings = settings; self.credentials = credentials; self.transport = transport
        self.blockedSkillPathPrefixes = blockedSkillPathPrefixes; self.profileResolver = profileResolver
        self.retryDelays = retryDelays
    }
    public func checkCapabilities() async -> AICapabilities {
        AICapabilities(installed: true, protocolCompatible: true, notes: ["OpenAI 호환 Chat Completions API"])
    }
    public func beginOfficialLogin() async throws -> URL? { nil }
    public func listAvailableSkills() async throws -> [DiscoveredSkill] { [] }
    public func getAccountStatus() async throws -> AIAccountState {
        guard try credentials.read(account: settings.credentialAccount(), allowAuthenticationUI: true)?.isEmpty == false else { return .loggedOut }
        _ = try await listAvailableModels()
        return .loggedIn(accountType: "OpenAI 호환 API", email: nil, planType: nil)
    }
    public func listAvailableModels() async throws -> [DiscoveredAIModel] {
        let response = try await transport.send(authorizedRequest(path: "models", allowAuthenticationUI: true))
        guard response.status == 200 else { throw Self.responseError(response) }
        guard let object = try? JSONDecoder().decode(JSONValue.self, from: response.body),
              let models = object["data"]?.arrayValue else {
            throw AIProviderError(.protocolMismatch, "API 모델 목록 형식이 올바르지 않습니다. 모델 이름을 직접 지정할 수 있습니다.")
        }
        var seen = Set<String>()
        return models.compactMap { item in
            guard let id = item["id"]?.stringValue, !id.isEmpty, seen.insert(id).inserted else { return nil }
            return DiscoveredAIModel(id: id, title: id, isDefault: id == settings.model, supportedEfforts: Self.efforts(item),
                                     defaultEffort: item["reasoning"]?["default_effort"]?.stringValue)
        }
    }
    /// The standard model list has no effort field; servers that host several models add their own.
    static func efforts(_ model: JSONValue) -> [String] {
        let listed = model["capabilities"]?["supported_reasoning_efforts"] ?? model["reasoning"]?["supported_efforts"]
        var efforts = (listed?.arrayValue ?? []).compactMap(\.stringValue).filter { !$0.isEmpty }
        if !efforts.isEmpty, let off = model["reasoning"]?["disable"]?["reasoning_effort"]?.stringValue, !efforts.contains(off) {
            efforts.insert(off, at: 0)
        }
        return efforts
    }
    public func run(_ input: AIJobInput) async throws -> AIJobOutput {
        guard jobs[input.jobId] == nil else { throw AIProviderError(.protocolMismatch, "동일한 AI 작업이 이미 진행 중입니다.") }
        let task = Task { try await perform(input) }
        jobs[input.jobId] = task
        defer { jobs.removeValue(forKey: input.jobId) }
        do {
            return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        } catch is CancellationError { throw AIProviderError(.cancelled, "AI 요청을 취소했습니다.") }
    }
    public func cancel(jobId: String) async { jobs[jobId]?.cancel() }

    private func perform(_ input: AIJobInput) async throws -> AIJobOutput {
        try settings.validate(); try Task.checkCancellation()
        let profile = try profileResolver?(input.jobType) ?? AITaskProfile()
        let model = profile.model ?? settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        var instructions = try ChatGPTSkillInstructions.appending(input.skill, to: input.instructions,
                                                                  blockedPathPrefixes: blockedSkillPathPrefixes)
        instructions += "\nReturn only a JSON object matching the requested output contract."
        if input.jobType == .submissionWeekly {
            let schema = try JSONEncoder().encode(SubmissionOutputSchema.schema)
            instructions += "\nJSON output schema: " + String(decoding: schema, as: UTF8.self)
        }
        var body: [String: JSONValue] = [
            "model": .string(model), "stream": .bool(false),
            "messages": .array([
                .object(["role": .string("system"), "content": .string(instructions)]),
                .object(["role": .string("user"), "content": .string(input.payloadJSON)])
            ]),
            "response_format": .object(["type": .string("json_object")])
        ]
        let isDeepSeek = settings.isDeepSeekAPI
        if let effort = profile.effort ?? (isDeepSeek ? AIConnectionSettings.deepSeekAutomaticEffort(for: input.jobType) : nil) {
            body["reasoning_effort"] = .string(effort)
        }
        // DeepSeek stops at 8K (64K while thinking) output tokens unless told otherwise, which cuts
        // long reports in the middle of the JSON. Other servers reject limits above their own.
        if isDeepSeek { body["max_tokens"] = .number(131_072) }
        var request = try authorizedRequest(path: "chat/completions")
        request.httpMethod = "POST"; request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(JSONValue.object(body))
        var response = try await send(request)
        // A DeepSeek model behind another server keeps that server's default limit. Ask for more only
        // after an answer was cut off, and keep the first response if the server refuses the limit.
        if !isDeepSeek, model.lowercased().contains("deepseek"), Self.finishReason(response) == "length" {
            body["max_tokens"] = .number(65_536)
            request.httpBody = try JSONEncoder().encode(JSONValue.object(body))
            let longer = try await send(request)
            if longer.status == 200 { response = longer }
        }
        return try output(response, input: input, model: model)
    }
    /// 일시적인 오류와 끊긴 연결만 다시 보낸다. 시간 초과는 이미 오래 기다린 뒤이므로 다시 보내지 않는다.
    private func send(_ request: URLRequest) async throws -> ChatGPTHTTPResponse {
        for delay in retryDelays {
            do {
                let response = try await transport.send(request)
                try Task.checkCancellation()
                guard Self.isTransient(response) else { return response }
            } catch let error as AIProviderError where error.errorClass == .network {
                try Task.checkCancellation()
            }
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        let response = try await transport.send(request)
        try Task.checkCancellation()
        return response
    }
    private static func finishReason(_ response: ChatGPTHTTPResponse) -> String? {
        guard response.status == 200 else { return nil }
        return (try? JSONDecoder().decode(JSONValue.self, from: response.body))?["choices"]?.arrayValue?.first?["finish_reason"]?.stringValue
    }
    private func output(_ response: ChatGPTHTTPResponse, input: AIJobInput, model: String) throws -> AIJobOutput {
        guard response.status == 200 else { throw Self.responseError(response) }
        guard let object = try? JSONDecoder().decode(JSONValue.self, from: response.body),
              let choice = object["choices"]?.arrayValue?.first,
              choice["finish_reason"]?.stringValue == "stop",
              let content = choice["message"]?["content"]?.stringValue.map(Self.unfenced), !content.isEmpty,
              content.utf8.count <= (input.jobType == .meetingSummary ? 65_536 : 1_048_576),
              let json = try? JSONDecoder().decode(JSONValue.self, from: Data(content.utf8)),
              case .object = json else {
            throw AIProviderError(.outputInvalid, "API가 완전한 JSON 결과를 반환하지 않았습니다. 초안은 저장하지 않았습니다.")
        }
        return AIJobOutput(rawJSON: content, model: object["model"]?.stringValue ?? model,
                           providerRef: object["id"]?.stringValue)
    }
    /// 서버 과부하·교체(DeepSeek은 200 응답의 finish_reason으로도 알린다)와, DeepSeek JSON 모드가 JSON이 아닌 출력을 공백으로 바꿔 보내는 경우.
    /// 한도·잔액·인증 오류는 다시 보내지 않는다.
    static func isTransient(_ response: ChatGPTHTTPResponse) -> Bool {
        if [500, 502, 503, 504].contains(response.status) { return true }
        guard response.status == 200,
              let choice = (try? JSONDecoder().decode(JSONValue.self, from: response.body))?["choices"]?.arrayValue?.first,
              let reason = choice["finish_reason"]?.stringValue else { return false }
        if ["insufficient_system_resource", "aborted"].contains(reason) { return true }
        guard reason == "stop", let content = choice["message"]?["content"]?.stringValue else { return false }
        return content.allSatisfy(\.isWhitespace)
    }
    /// 호환 서버가 JSON 앞에 붙이는 추론 과정(<think>)과 코드 펜스만 벗긴다.
    static func unfenced(_ content: String) -> String {
        var trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<think>"), let end = trimmed.range(of: "</think>") {
            trimmed = trimmed[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard trimmed.hasPrefix("```"), trimmed.hasSuffix("```"), let newline = trimmed.firstIndex(of: "\n") else { return trimmed }
        return String(trimmed[trimmed.index(after: newline)...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func authorizedRequest(path: String, allowAuthenticationUI: Bool = false) throws -> URLRequest {
        let endpoint = try settings.endpoint()
        guard let key = try credentials.read(account: settings.credentialAccount(),
                                             allowAuthenticationUI: allowAuthenticationUI), !key.isEmpty,
              !key.contains("\r"), !key.contains("\n") else {
            throw AIProviderError(.notLoggedIn, "이 API 주소의 키를 설정에서 저장하세요.")
        }
        var request = URLRequest(url: endpoint.appendingPathComponent(path))
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
    static func responseError(_ response: ChatGPTHTTPResponse) -> AIProviderError {
        switch response.status {
        case 401: return AIProviderError(.notLoggedIn, "API 키를 확인하세요.")
        case 402: return AIProviderError(.rateLimited, "API 잔액 또는 크레딧이 부족합니다. 공급자의 결제·사용량을 확인하세요.")
        case 403: return AIProviderError(.policyRestricted, "API 계정 또는 조직 정책에서 요청을 허용하지 않습니다.")
        case 429: return AIProviderError(.rateLimited, "API 요청 한도에 도달했습니다. 공급자의 사용량과 재시도 시각을 확인하세요.")
        case 500...599: return AIProviderError(.network, "API 서버에 연결을 완료하지 못했습니다.")
        default: return AIProviderError(.protocolMismatch, "API 주소·모델·요청 지원 범위를 확인하세요.")
        }
    }
}
