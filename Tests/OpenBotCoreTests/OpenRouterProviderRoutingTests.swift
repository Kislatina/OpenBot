import Foundation
import Testing
@testable import OpenBotCore

@Suite("OpenRouter Provider Routing Tests")
struct OpenRouterProviderRoutingTests {

    @Test("Default routing produces nil provider payload and unmodified model ID")
    func testDefaultBalancedRouting() {
        let config = AIRoutingConfig(provider: .openRouter)
        #expect(config.openRouterRouting.isDefault)
        #expect(OpenRouterClient.resolvedModelID("deepseek/deepseek-v4.1-flash-1017", config: config) == "deepseek/deepseek-v4.1-flash-1017")
        #expect(OpenRouterClient.buildProviderRoutingPayload(for: "deepseek/deepseek-v4.1-flash-1017", config: config) == nil)
    }

    @Test("Nitro and Floor routing modes append model suffix when no variant exists")
    func testNitroAndFloorShortcuts() {
        var nitroConfig = AIRoutingConfig(provider: .openRouter)
        nitroConfig.openRouterRouting.routingMode = .nitro
        #expect(OpenRouterClient.resolvedModelID("deepseek/deepseek-v4.1-flash-1017", config: nitroConfig) == "deepseek/deepseek-v4.1-flash-1017:nitro")
        #expect(OpenRouterClient.buildProviderRoutingPayload(for: "deepseek/deepseek-v4.1-flash-1017", config: nitroConfig) == nil)

        var floorConfig = AIRoutingConfig(provider: .openRouter)
        floorConfig.openRouterRouting.routingMode = .floor
        #expect(OpenRouterClient.resolvedModelID("deepseek/deepseek-v4.1-flash-1017", config: floorConfig) == "deepseek/deepseek-v4.1-flash-1017:floor")
        #expect(OpenRouterClient.buildProviderRoutingPayload(for: "deepseek/deepseek-v4.1-flash-1017", config: floorConfig) == nil)
    }

    @Test("Nitro and Floor fall back to sort field if model already has a variant suffix")
    func testNitroAndFloorWithExistingVariantSuffix() {
        var nitroConfig = AIRoutingConfig(provider: .openRouter)
        nitroConfig.openRouterRouting.routingMode = .nitro
        #expect(OpenRouterClient.resolvedModelID("deepseek/deepseek-r1:free", config: nitroConfig) == "deepseek/deepseek-r1:free")
        #expect(OpenRouterClient.buildProviderRoutingPayload(for: "deepseek/deepseek-r1:free", config: nitroConfig)?.sort == "throughput")

        var floorConfig = AIRoutingConfig(provider: .openRouter)
        floorConfig.openRouterRouting.routingMode = .floor
        #expect(OpenRouterClient.resolvedModelID("anthropic/claude-3.7-sonnet:thinking", config: floorConfig) == "anthropic/claude-3.7-sonnet:thinking")
        #expect(OpenRouterClient.buildProviderRoutingPayload(for: "anthropic/claude-3.7-sonnet:thinking", config: floorConfig)?.sort == "price")
    }

    @Test("Sort modes emit exact OpenRouter sort strings without modifying model ID")
    func testExplicitSortModes() {
        let cases: [(OpenRouterRoutingMode, String)] = [
            (.fastestThroughput, "throughput"),
            (.lowestLatency, "latency"),
            (.cheapestPrice, "price")
        ]

        for (mode, expectedSort) in cases {
            var config = AIRoutingConfig(provider: .openRouter)
            config.openRouterRouting.routingMode = mode
            let model = "meta-llama/llama-3.3-70b-instruct"
            #expect(OpenRouterClient.resolvedModelID(model, config: config) == model)
            let payload = OpenRouterClient.buildProviderRoutingPayload(for: model, config: config)
            #expect(payload?.sort == expectedSort)
            #expect(payload?.order == nil)
            #expect(payload?.only == nil)
            #expect(payload?.ignore == nil)
            #expect(payload?.allow_fallbacks == nil)
            #expect(payload?.data_collection == nil)
        }
    }

    @Test("Provider filters, fallbacks, and zero data collection serialize accurately")
    func testProviderFiltersAndPrivacyFlags() throws {
        var config = AIRoutingConfig(provider: .openRouter)
        config.openRouterRouting = OpenRouterProviderPreferences(
            routingMode: .cheapestPrice,
            preferredProviders: ["DeepInfra", "Fireworks", "deepinfra"],
            onlyProviders: ["DeepInfra", "Together"],
            ignoredProviders: ["Azure"],
            allowFallbacks: false,
            denyDataCollection: true
        )

        #expect(!config.openRouterRouting.isDefault)
        let payload = try #require(OpenRouterClient.buildProviderRoutingPayload(for: "deepseek/deepseek-v4.1-flash-1017", config: config))
        #expect(payload.sort == "price")
        #expect(payload.order == ["DeepInfra", "Fireworks"])
        #expect(payload.only == ["DeepInfra", "Together"])
        #expect(payload.ignore == ["Azure"])
        #expect(payload.allow_fallbacks == false)
        #expect(payload.data_collection == "deny")

        let jsonData = try JSONEncoder().encode(payload)
        let jsonObject = try #require(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        #expect(jsonObject["sort"] as? String == "price")
        #expect(jsonObject["order"] as? [String] == ["DeepInfra", "Fireworks"])
        #expect(jsonObject["only"] as? [String] == ["DeepInfra", "Together"])
        #expect(jsonObject["ignore"] as? [String] == ["Azure"])
        #expect(jsonObject["allow_fallbacks"] as? Bool == false)
        #expect(jsonObject["data_collection"] as? String == "deny")
    }

    @Test("Non-OpenRouter providers ignore OpenRouter routing preferences")
    func testNonOpenRouterProvidersIgnoreRouting() {
        for provider in [AIProviderKind.anthropic, .openAI, .ollama] {
            var config = AIRoutingConfig(provider: provider)
            config.openRouterRouting = OpenRouterProviderPreferences(
                routingMode: .nitro,
                preferredProviders: ["DeepInfra"],
                allowFallbacks: false,
                denyDataCollection: true
            )
            #expect(OpenRouterClient.resolvedModelID("gpt-4o", config: config) == "gpt-4o")
            #expect(OpenRouterClient.buildProviderRoutingPayload(for: "gpt-4o", config: config) == nil)
        }
    }

    @Test("AIRoutingConfig decodes legacy JSON without openRouterRouting and round-trips new fields")
    func testConfigCodableCompatibility() throws {
        let legacyJSON = Data("{\"provider\": \"openrouter\", \"primaryModel\": \"deepseek/deepseek-v4.1-flash-1017\"}".utf8)
        let decodedLegacy = try JSONDecoder().decode(AIRoutingConfig.self, from: legacyJSON)
        #expect(decodedLegacy.openRouterRouting == OpenRouterProviderPreferences())
        #expect(decodedLegacy.openRouterRouting.routingMode == .balanced)

        var custom = AIRoutingConfig(provider: .openRouter)
        custom.openRouterRouting = OpenRouterProviderPreferences(
            routingMode: .lowestLatency,
            preferredProviders: OpenRouterProviderPreferences.parseProviderList(" DeepInfra , Fireworks , "),
            onlyProviders: [],
            ignoredProviders: ["Novita"],
            allowFallbacks: false,
            denyDataCollection: true
        )
        let encoded = try JSONEncoder().encode(custom)
        let roundTripped = try JSONDecoder().decode(AIRoutingConfig.self, from: encoded)
        #expect(roundTripped == custom)
        #expect(roundTripped.openRouterRouting.preferredProviders == ["DeepInfra", "Fireworks"])
    }
}
