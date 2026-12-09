import Foundation
import Testing
@testable import OpenBotCore

@Suite("Model Reasoning, Auto Decision Routing & Fallback Model Tests")
struct ReasoningAndFallbackTests {

    @Test("ModelReasoningCapability detects hybrid, always-on, unsupported, and unknown models accurately")
    func capabilityDetection() {
        // Hybrid (supports scaling + Off/none)
        #expect(ModelReasoningCapability.detect(model: "anthropic/claude-sonnet-4") == .hybrid)
        #expect(ModelReasoningCapability.detect(model: "google/gemini-2.5-flash") == .hybrid)
        #expect(ModelReasoningCapability.detect(model: "openai/gpt-5.1") == .hybrid)
        #expect(ModelReasoningCapability.detect(model: "qwen/qwen3-235b-a22b") == .hybrid)
        #expect(ModelReasoningCapability.detect(model: "deepseek/deepseek-v3.2") == .hybrid)
        #expect(ModelReasoningCapability.detect(model: "x-ai/grok-4") == .hybrid)

        // Always-on reasoning (cannot disable; min Low)
        #expect(ModelReasoningCapability.detect(model: "openai/o3-mini") == .alwaysOn)
        #expect(ModelReasoningCapability.detect(model: "openai/o1") == .alwaysOn)
        #expect(ModelReasoningCapability.detect(model: "deepseek/deepseek-r1") == .alwaysOn)
        #expect(ModelReasoningCapability.detect(model: "anthropic/claude-3.7-sonnet:thinking") == .alwaysOn)

        // Standard non-reasoning models (omit reasoning params)
        #expect(ModelReasoningCapability.detect(model: "openai/gpt-4o") == .unsupported)
        #expect(ModelReasoningCapability.detect(model: "meta-llama/llama-3.3-70b-instruct") == .unsupported)
        #expect(ModelReasoningCapability.detect(model: "anthropic/claude-3.5-sonnet") == .unsupported)

        // Unknown / custom model
        #expect(ModelReasoningCapability.detect(model: "acme/custom-model-v1") == .unknown)
    }

    @Test("Capability clamping enforces Off on hybrid, Low minimum on always-on, and nil on unsupported")
    func capabilityClamping() {
        let hybridOff = ModelReasoningCapability.hybrid.clamp(.none, allowNoReasoning: true)
        #expect(hybridOff.effort == ResolvedReasoningEffort.none)
        #expect(hybridOff.wasClamped == false)

        let hybridNoOff = ModelReasoningCapability.hybrid.clamp(.none, allowNoReasoning: false)
        #expect(hybridNoOff.effort == .minimal)
        #expect(hybridNoOff.wasClamped == true)

        let alwaysOnOff = ModelReasoningCapability.alwaysOn.clamp(.none, allowNoReasoning: true)
        #expect(alwaysOnOff.effort == .low)
        #expect(alwaysOnOff.wasClamped == true)

        let unsupported = ModelReasoningCapability.unsupported.clamp(.high, allowNoReasoning: true)
        #expect(unsupported.effort == nil)
        #expect(unsupported.wasClamped == true)
    }

    @Test("Goal Policy Matrix dials effort down for Cheapest and up for Best Effort")
    func goalPolicyMatrix() {
        // Simple task across goals on a hybrid model
        let simpleCheap = ReasoningPolicyEngine.mapToEffort(
            complexity: .simple,
            needsReasoningProbability: 0.40,
            recommendedEffort: nil,
            recommendedConfidence: 0,
            goal: .cheapest,
            allowNoReasoning: true,
            capability: .hybrid
        )
        let simpleBalanced = ReasoningPolicyEngine.mapToEffort(
            complexity: .simple,
            needsReasoningProbability: 0.40,
            recommendedEffort: nil,
            recommendedConfidence: 0,
            goal: .balanced,
            allowNoReasoning: true,
            capability: .hybrid
        )
        let simpleBest = ReasoningPolicyEngine.mapToEffort(
            complexity: .simple,
            needsReasoningProbability: 0.40,
            recommendedEffort: nil,
            recommendedConfidence: 0,
            goal: .bestEffort,
            allowNoReasoning: true,
            capability: .hybrid
        )
        #expect(simpleCheap.effort == ResolvedReasoningEffort.none)
        #expect(simpleBalanced.effort == .low)
        #expect(simpleBest.effort == .medium)

        // Moderate task across goals
        let modCheap = ReasoningPolicyEngine.mapToEffort(
            complexity: .moderate,
            needsReasoningProbability: 0.65,
            recommendedEffort: nil,
            recommendedConfidence: 0,
            goal: .cheapest,
            allowNoReasoning: true,
            capability: .hybrid
        )
        let modBalanced = ReasoningPolicyEngine.mapToEffort(
            complexity: .moderate,
            needsReasoningProbability: 0.65,
            recommendedEffort: nil,
            recommendedConfidence: 0,
            goal: .balanced,
            allowNoReasoning: true,
            capability: .hybrid
        )
        let modBest = ReasoningPolicyEngine.mapToEffort(
            complexity: .moderate,
            needsReasoningProbability: 0.65,
            recommendedEffort: nil,
            recommendedConfidence: 0,
            goal: .bestEffort,
            allowNoReasoning: true,
            capability: .hybrid
        )
        #expect(modCheap.effort == .minimal)
        #expect(modBalanced.effort == .medium)
        #expect(modBest.effort == .high)

        // Complex task: Cheapest stays at Medium, Best Effort escalates to Max on high needs_reasoning
        let complexCheap = ReasoningPolicyEngine.mapToEffort(
            complexity: .complex,
            needsReasoningProbability: 0.90,
            recommendedEffort: nil,
            recommendedConfidence: 0,
            goal: .cheapest,
            allowNoReasoning: true,
            capability: .hybrid
        )
        let complexBest = ReasoningPolicyEngine.mapToEffort(
            complexity: .complex,
            needsReasoningProbability: 0.90,
            recommendedEffort: nil,
            recommendedConfidence: 0,
            goal: .bestEffort,
            allowNoReasoning: true,
            capability: .hybrid
        )
        #expect(complexCheap.effort == .medium)
        #expect(complexBest.effort == .max)

        // Always-on model under Cheapest + trivial clamps Off -> Low
        let alwaysOnTrivial = ReasoningPolicyEngine.mapToEffort(
            complexity: .trivial,
            needsReasoningProbability: 0.05,
            recommendedEffort: nil,
            recommendedConfidence: 0,
            goal: .cheapest,
            allowNoReasoning: true,
            capability: .alwaysOn
        )
        #expect(alwaysOnTrivial.effort == .low)
        #expect(alwaysOnTrivial.wasClamped == true)
    }

    @Test("ReasoningPolicyEngine consults DecisionModelClient in Auto mode and adapts to Cheapest vs Best Effort")
    func autoReasoningWithDecisionModel() async throws {
        let session = makeMockSession { request in
            let responseJSON = """
            {
              "answers": {
                "task_complexity": { "type": "choice", "choice": "moderate", "confidence": 0.91 },
                "needs_reasoning": { "type": "noul", "noul": 0.62, "confidence": 0.85 },
                "recommended_effort": { "type": "choice", "choice": "low", "confidence": 0.82 }
              },
              "usageMetadata": { "promptTokenCount": 90, "candidatesTokenCount": 0, "totalTokenCount": 90 }
            }
            """
            let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (http, Data(responseJSON.utf8))
        }

        let decisionClient = DecisionModelClient(session: session)
        let decisionCfg = DecisionModelConfig(
            enabled: true,
            provider: .openRouterDecisions,
            endpointURL: "https://mock.openbot.local/api/alpha/decisions",
            model: "liquid/d1.3-ultra",
            useForReasoningSelection: true
        )

        var cheapAI = AIRoutingConfig(
            provider: .openRouter,
            primaryModel: "anthropic/claude-sonnet-4",
            reasoning: ModelReasoningConfig(level: .auto, optimizationGoal: .cheapest, allowNoReasoning: true)
        )
        let cheapRes = await ReasoningPolicyEngine.resolve(
            aiConfig: cheapAI,
            decisionConfig: decisionCfg,
            decisionAPIKey: "test-key",
            model: cheapAI.primaryModel,
            userPrompt: "Refactor this Swift function to avoid retain cycles.",
            decisionClient: decisionClient
        )
        #expect(cheapRes.source == .decisionModel)
        #expect(cheapRes.effectiveEffort == .minimal)

        cheapAI.reasoning.optimizationGoal = .bestEffort
        let bestRes = await ReasoningPolicyEngine.resolve(
            aiConfig: cheapAI,
            decisionConfig: decisionCfg,
            decisionAPIKey: "test-key",
            model: cheapAI.primaryModel,
            userPrompt: "Refactor this Swift function to avoid retain cycles.",
            decisionClient: decisionClient
        )
        #expect(bestRes.source == .decisionModel)
        #expect(bestRes.effectiveEffort == .high)
    }

    @Test("ReasoningPolicyEngine uses local heuristic fallback when Decision Model is disabled and short-circuits unsupported models")
    func localFallbackAndUnsupportedShortCircuit() async {
        let disabledDecision = DecisionModelConfig(enabled: false)
        let ai = AIRoutingConfig(
            provider: .openRouter,
            primaryModel: "google/gemini-2.5-flash",
            reasoning: ModelReasoningConfig(level: .auto, optimizationGoal: .balanced, allowNoReasoning: true)
        )

        let trivial = await ReasoningPolicyEngine.resolve(
            aiConfig: ai,
            decisionConfig: disabledDecision,
            decisionAPIKey: nil,
            model: ai.primaryModel,
            userPrompt: "Thanks!"
        )
        #expect(trivial.source == .heuristicFallback)
        #expect(trivial.effectiveEffort == ResolvedReasoningEffort.none)

        let hard = await ReasoningPolicyEngine.resolve(
            aiConfig: ai,
            decisionConfig: disabledDecision,
            decisionAPIKey: nil,
            model: ai.primaryModel,
            userPrompt: "Debug this race condition and deadlock in our concurrent Swift actor architecture and optimize the algorithm:\n```swift\nactor Store {}\n```"
        )
        #expect(hard.source == .heuristicFallback)
        #expect(hard.effectiveEffort == .high || hard.effectiveEffort == .max)

        // Unsupported model short-circuits with nil effort
        let unsupported = await ReasoningPolicyEngine.resolve(
            aiConfig: ai,
            decisionConfig: disabledDecision,
            decisionAPIKey: nil,
            model: "openai/gpt-4o",
            userPrompt: "Prove Fermat's theorem"
        )
        #expect(unsupported.source == .modelUnsupported)
        #expect(unsupported.effectiveEffort == nil)
    }

    @Test("Provider reasoning payloads map effort cleanly across OpenRouter, Anthropic, OpenAI, and Ollama")
    func providerPayloadMapping() {
        // OpenRouter hybrid Off -> effort: "none"
        let orOff = OpenRouterClient.buildOpenRouterReasoningPayload(for: "anthropic/claude-sonnet-4", effort: ResolvedReasoningEffort.none)
        #expect(orOff.payload == OpenRouterReasoningPayload(effort: "none"))
        #expect(orOff.appliedEffort == ResolvedReasoningEffort.none)

        // OpenRouter max -> effort: "xhigh"
        let orMax = OpenRouterClient.buildOpenRouterReasoningPayload(for: "google/gemini-2.5-pro", effort: .max)
        #expect(orMax.payload == OpenRouterReasoningPayload(effort: "xhigh"))

        // OpenRouter always-on model with .none -> clamped to "low"
        let orR1 = OpenRouterClient.buildOpenRouterReasoningPayload(for: "deepseek/deepseek-r1", effort: ResolvedReasoningEffort.none)
        #expect(orR1.payload == OpenRouterReasoningPayload(effort: "low"))
        #expect(orR1.appliedEffort == .low)

        // OpenRouter standard non-reasoning model -> nil
        let orUnsupported = OpenRouterClient.buildOpenRouterReasoningPayload(for: "openai/gpt-4o", effort: .high)
        #expect(orUnsupported.payload == nil)
        #expect(orUnsupported.appliedEffort == nil)

        // Anthropic extended thinking: medium -> enabled + 6144; none -> nil (omitted)
        let anthMed = OpenRouterClient.buildAnthropicThinkingPayload(for: "claude-sonnet-4-20250514", effort: .medium)
        #expect(anthMed.payload == AnthropicThinkingPayload(type: "enabled", budget_tokens: 6144))
        let anthOff = OpenRouterClient.buildAnthropicThinkingPayload(for: "claude-sonnet-4-20250514", effort: ResolvedReasoningEffort.none)
        #expect(anthOff.payload == nil)
        #expect(anthOff.appliedEffort == ResolvedReasoningEffort.none)

        // OpenAI & Ollama
        let oai = OpenRouterClient.buildOpenAIReasoningEffort(for: "gpt-5.1", effort: ResolvedReasoningEffort.none, provider: .openAI)
        #expect(oai.value == "none")
        let ollamaQwen = OpenRouterClient.buildOpenAIReasoningEffort(for: "qwen3:14b", effort: .high, provider: .ollama)
        #expect(ollamaQwen.value == "high")
        let ollamaLlama = OpenRouterClient.buildOpenAIReasoningEffort(for: "llama3.2:latest", effort: .high, provider: .ollama)
        #expect(ollamaLlama.value == nil)
    }

    @Test("OpenRouterClient automatically fails over to fallbackModel on 429/503 and adapts reasoning payload")
    func fallbackModelFailover() async throws {
        let recordedBodies = RequestRecorder()
        let session = makeMockSession { request in
            let bodyData = readRequestBody(request)
            let json = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
            let model = json["model"] as? String ?? ""
            recordedBodies.append(json)

            if model == "anthropic/claude-sonnet-4" {
                let http = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!
                return (http, Data("{\"error\":\"rate limited\"}".utf8))
            }

            let okBody = """
            {
              "choices": [{ "message": { "content": "Hello from fallback!" } }],
              "usage": { "prompt_tokens": 20, "completion_tokens": 5, "total_tokens": 25 }
            }
            """
            let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (http, Data(okBody.utf8))
        }

        let client = OpenRouterClient(session: session)
        let config = AIRoutingConfig(
            provider: .openRouter,
            baseURL: "https://mock.openbot.local/api/v1",
            primaryModel: "anthropic/claude-sonnet-4",
            fallbackModel: "openai/gpt-4o"
        )

        let result = try await client.completeChatWithUsage(
            config: config,
            apiKey: "test-key",
            messages: [ChatMessage(role: "user", content: "Hello")],
            reasoningEffort: .high
        )

        #expect(result.text == "Hello from fallback!")
        #expect(result.didUseFallbackModel == true)
        #expect(result.usedModel == "openai/gpt-4o")
        #expect(result.appliedReasoningEffort == nil)

        let bodies = recordedBodies.snapshot()
        #expect(bodies.count == 2)
        // First request sent to primary WITH reasoning.effort = "high"
        #expect(bodies[0]["model"] as? String == "anthropic/claude-sonnet-4")
        let firstReasoning = bodies[0]["reasoning"] as? [String: Any]
        #expect(firstReasoning?["effort"] as? String == "high")
        // Second request sent to fallback (gpt-4o) WITHOUT reasoning payload
        #expect(bodies[1]["model"] as? String == "openai/gpt-4o")
        #expect(bodies[1]["reasoning"] == nil)
    }

    @Test("Fallback error classification retries 400/422/429/5xx/404/network and never masks 401/403/cancellation")
    func fallbackErrorClassification() {
        #expect(OpenRouterClient.shouldTriggerModelFallback(for: OpenRouterError.httpError(statusCode: 429, body: "rate limit")))
        #expect(OpenRouterClient.shouldTriggerModelFallback(for: OpenRouterError.httpError(statusCode: 503, body: "unavailable")))
        #expect(OpenRouterClient.shouldTriggerModelFallback(for: OpenRouterError.httpError(statusCode: 404, body: "model not found")))
        #expect(OpenRouterClient.shouldTriggerModelFallback(for: OpenRouterError.httpError(statusCode: 400, body: "No endpoints found for model")))
        #expect(OpenRouterClient.shouldTriggerModelFallback(for: OpenRouterError.httpError(statusCode: 400, body: "{\"error\":{\"message\":\"Provider returned error\",\"code\":400}}")))
        #expect(OpenRouterClient.shouldTriggerModelFallback(for: OpenRouterError.httpError(statusCode: 422, body: "unprocessable")))
        #expect(OpenRouterClient.shouldTriggerModelFallback(for: URLError(.timedOut)))

        #expect(!OpenRouterClient.shouldTriggerModelFallback(for: OpenRouterError.httpError(statusCode: 401, body: "invalid key")))
        #expect(!OpenRouterClient.shouldTriggerModelFallback(for: OpenRouterError.httpError(statusCode: 403, body: "forbidden")))
        #expect(!OpenRouterClient.shouldTriggerModelFallback(for: OpenRouterError.missingAPIKey))
        #expect(!OpenRouterClient.shouldTriggerModelFallback(for: CancellationError()))
        #expect(!OpenRouterClient.shouldTriggerModelFallback(for: URLError(.cancelled)))
    }

    @Test("sanitizeToolArgumentsJSON guarantees valid JSON for empty or malformed model tool arguments")
    func sanitizeToolArgumentsJSON() throws {
        #expect(OpenRouterClient.sanitizeToolArgumentsJSON(nil) == "{}")
        #expect(OpenRouterClient.sanitizeToolArgumentsJSON("") == "{}")
        #expect(OpenRouterClient.sanitizeToolArgumentsJSON("   \n ") == "{}")
        #expect(OpenRouterClient.sanitizeToolArgumentsJSON("{\"query\":\"test\"}") == "{\"query\":\"test\"}")

        let repaired = OpenRouterClient.sanitizeToolArgumentsJSON("{broken json")
        let obj = try #require(JSONSerialization.jsonObject(with: Data(repaired.utf8)) as? [String: Any])
        #expect(obj["_raw"] as? String == "{broken json")
    }

    @Test("AIRoutingConfig and DecisionModelConfig decode legacy JSON and round-trip reasoning + fallbackModel")
    func configCodableRoundTrip() throws {
        let legacyAI = Data("{\"provider\":\"openrouter\",\"primaryModel\":\"anthropic/claude-sonnet-4\"}".utf8)
        let decodedLegacy = try JSONDecoder().decode(AIRoutingConfig.self, from: legacyAI)
        #expect(decodedLegacy.fallbackModel == "")
        #expect(decodedLegacy.effectiveFallbackModel() == nil)
        #expect(decodedLegacy.reasoning == ModelReasoningConfig(level: .auto, optimizationGoal: .balanced, allowNoReasoning: true))

        var custom = AIRoutingConfig(
            provider: .openRouter,
            primaryModel: "anthropic/claude-sonnet-4",
            fallbackModel: "google/gemini-2.5-flash",
            reasoning: ModelReasoningConfig(level: .auto, optimizationGoal: .cheapest, allowNoReasoning: true)
        )
        #expect(custom.effectiveFallbackModel() == "google/gemini-2.5-flash")
        custom.fallbackModel = "anthropic/claude-sonnet-4"
        #expect(custom.effectiveFallbackModel() == nil) // identical to primary -> disabled
        custom.fallbackModel = "google/gemini-2.5-flash"

        let roundTripped = try JSONDecoder().decode(AIRoutingConfig.self, from: JSONEncoder().encode(custom))
        #expect(roundTripped == custom)

        let legacyDecision = try JSONDecoder().decode(DecisionModelConfig.self, from: Data("{}".utf8))
        #expect(legacyDecision.useForReasoningSelection == true)
    }

    @Test("ChatCommandRouter parses /reasoning and aliases cleanly")
    func reasoningSlashCommandParsing() {
        #expect(ChatCommandRouter.parse("/reasoning") == .reasoning(.status))
        #expect(ChatCommandRouter.parse("/reasoning auto") == .reasoning(.setLevel(.auto)))
        #expect(ChatCommandRouter.parse("/reasoning off") == .reasoning(.setLevel(.none)))
        #expect(ChatCommandRouter.parse("/think high") == .reasoning(.setLevel(.high)))
        #expect(ChatCommandRouter.parse("/effort xhigh") == .reasoning(.setLevel(.max)))
        #expect(ChatCommandRouter.parse("/reasoning goal cheapest") == .reasoning(.setGoal(.cheapest)))
        #expect(ChatCommandRouter.parse("/reasoning goal best") == .reasoning(.setGoal(.bestEffort)))
        #expect(ChatCommandRouter.parse("/reasoning allow_off false") == .reasoning(.setAllowNoReasoning(false)))
    }
}

// MARK: - Isolated URLProtocol Mock Helpers

private final class RequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [[String: Any]] = []

    func append(_ dict: [String: Any]) {
        lock.lock()
        items.append(dict)
        lock.unlock()
    }

    func snapshot() -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

private final class IsolatedMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var handlers: [String: @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)] = [:]

    static func register(id: String, handler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)) {
        lock.lock()
        handlers[id] = handler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let id = request.value(forHTTPHeaderField: "X-OpenBot-Mock-ID") ?? ""
        Self.lock.lock()
        let handler = Self.handlers[id]
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeMockSession(
    handler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
) -> URLSession {
    let id = UUID().uuidString
    IsolatedMockURLProtocol.register(id: id, handler: handler)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [IsolatedMockURLProtocol.self]
    config.httpAdditionalHeaders = ["X-OpenBot-Mock-ID": id]
    return URLSession(configuration: config)
}

private func readRequestBody(_ request: URLRequest) -> Data {
    if let body = request.httpBody {
        return body
    }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    let bufferSize = 4096
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
    defer { buffer.deallocate() }
    while stream.hasBytesAvailable {
        let read = stream.read(buffer, maxLength: bufferSize)
        if read > 0 {
            data.append(buffer, count: read)
        } else {
            break
        }
    }
    return data
}
