import OpenBotCore
import SwiftUI

struct AIRoutingView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    @State private var aiAPIKeyInput: String = ""
    @State private var decisionAPIKeyInput: String = ""
    @State private var realtimeAPIKeyInput: String = ""
    @State private var ttsAPIKeyInput: String = ""
    @State private var showAdvancedDecision: Bool = false
    @State private var showAdvancedProviderRouting: Bool = false
    @State private var preferredProvidersInput: String = ""
    @State private var onlyProvidersInput: String = ""
    @State private var ignoredProvidersInput: String = ""

    var body: some View {
        OBPageContainer(pageID: state.settingsPane) {
            if state.settingsPane == .provider {
                let ready = state.hasAIKey || state.config.ai.provider == .ollama
                OBPageHeader(title: "Model provider", subtitle: "Choose a default model and a backup for outages.", icon: "cpu") {
                    OBStatusBadge(
                        text: ready ? state.config.ai.provider.displayName : "API key required",
                        color: ready ? OBColor.positive : OBColor.warning
                    )
                }
            }

            switch state.settingsPane {
            case .chatGPT: ChatGPTSettings()
            case .decisions: decisionSection
            case .calls: realtimeVoiceSection
            case .efficiency: promptCacheSection
            case .test:
                connectionTestSection
                quickTestSection
            default: primaryAISection
            }
        }
    }

    // MARK: - Primary AI Routing

    private var primaryAISection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Primary model",
            footer: "Used for background work and specialists. To use a ChatGPT account for Chief, choose ChatGPT above."
        ) {
            OBRow(title: "Provider", subtitle: "Select the inference endpoint used for chat, planning, and background tasks") {
                Picker("Provider", selection: $bindable.config.ai.provider) {
                    ForEach(AIProviderKind.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
                .onChange(of: state.config.ai.provider) { _, newProvider in
                    state.config.ai.baseURL = newProvider.defaultBaseURL
                }
            }

            OBDivider()

            OBFieldGroup(label: "Base URL") {
                TextField("https://openrouter.ai/api/v1", text: $bindable.config.ai.baseURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
            }

            if state.config.ai.provider != .ollama {
                OBDivider()

                OBFieldGroup(
                    label: "API Key (macOS Keychain)",
                    badge: state.hasAIKey ? "Saved" : nil,
                    badgeColor: OBColor.positive
                ) {
                    HStack(spacing: 8) {
                        SecureField(
                            state.hasAIKey ? "Stored in Keychain — enter a new key to replace" : "sk-or-v1-...",
                            text: $aiAPIKeyInput
                        )
                        .textFieldStyle(.roundedBorder)

                        Button("Save Key") {
                            state.saveSecret(aiAPIKeyInput, for: .aiProviderAPIKey)
                            aiAPIKeyInput = ""
                        }
                        .buttonStyle(.bordered)
                        .disabled(aiAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if state.hasAIKey {
                            Button("Remove", role: .destructive) {
                                state.deleteSecret(for: .aiProviderAPIKey)
                            }
                            .buttonStyle(.bordered).tint(.red)
                        }
                    }
                }
            }

            OBDivider()

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Primary Model (chat & planning)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Model ID", text: $bindable.config.ai.primaryModel)
                        .accessibilityLabel("Primary model ID")
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Background Model (memory & summaries)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Model ID", text: $bindable.config.ai.backgroundModel)
                        .accessibilityLabel("Background model ID")
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            OBDivider()

            OBFieldGroup(
                label: "Fallback Model (automatic backup on rate-limit, 5xx, timeout, or outage)",
                badge: state.config.ai.effectiveFallbackModel() != nil ? "Active" : nil,
                badgeColor: OBColor.positive
            ) {
                HStack(spacing: 8) {
                    TextField("Optional backup model ID (e.g. google/gemini-2.5-flash)", text: $bindable.config.ai.fallbackModel)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .obAutosave(\.ai.fallbackModel)

                    if !state.config.ai.fallbackModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("Clear") {
                            state.config.ai.fallbackModel = ""
                            state.savePreference(\.ai.fallbackModel)
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }

            if !state.fetchedModels.isEmpty {
                OBDivider()

                OBRow(title: "Loaded Provider Models", subtitle: "Quickly assign a verified model ID to Primary Model") {
                    Picker("Select from loaded models", selection: $bindable.config.ai.primaryModel) {
                        if !state.fetchedModels.prefix(80).contains(where: { $0.id == state.config.ai.primaryModel }) {
                            Text(state.config.ai.primaryModel.isEmpty ? "Select a model" : state.config.ai.primaryModel)
                                .tag(state.config.ai.primaryModel)
                        }
                        ForEach(state.fetchedModels.prefix(80)) { model in
                            Text(model.id).tag(model.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 280)
                }
            }

            if state.config.ai.provider == .openRouter {
                OBDivider()

                OBRow(
                    title: "OpenRouter Provider Routing",
                    subtitle: state.config.ai.openRouterRouting.routingMode.subtitle
                ) {
                    Picker("OpenRouter Provider Routing", selection: $bindable.config.ai.openRouterRouting.routingMode) {
                        ForEach(OpenRouterRoutingMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                    .onChange(of: state.config.ai.openRouterRouting.routingMode) { _, _ in
                        state.savePreference(\.ai.openRouterRouting.routingMode)
                    }
                }

                OBDivider()

                DisclosureGroup("Provider Filters & Fallbacks (Optional)", isExpanded: $showAdvancedProviderRouting) {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Preferred Providers Order (comma-separated slugs)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            TextField("e.g. DeepInfra, Fireworks, Together", text: $preferredProvidersInput)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5, design: .monospaced))
                                .onChange(of: preferredProvidersInput) { _, newValue in
                                    state.config.ai.openRouterRouting.preferredProviders = OpenRouterProviderPreferences.parseProviderList(newValue)
                                }
                                .obAutosave(\.ai.openRouterRouting.preferredProviders)
                        }

                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Only Allow Providers")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                TextField("e.g. Anthropic, DeepInfra", text: $onlyProvidersInput)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .onChange(of: onlyProvidersInput) { _, newValue in
                                        state.config.ai.openRouterRouting.onlyProviders = OpenRouterProviderPreferences.parseProviderList(newValue)
                                    }
                                    .obAutosave(\.ai.openRouterRouting.onlyProviders)
                            }
                            .frame(maxWidth: .infinity)

                            VStack(alignment: .leading, spacing: 5) {
                                Text("Ignore Providers")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                TextField("e.g. Azure, Novita", text: $ignoredProvidersInput)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .onChange(of: ignoredProvidersInput) { _, newValue in
                                        state.config.ai.openRouterRouting.ignoredProviders = OpenRouterProviderPreferences.parseProviderList(newValue)
                                    }
                                    .obAutosave(\.ai.openRouterRouting.ignoredProviders)
                            }
                            .frame(maxWidth: .infinity)
                        }

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Allow Provider Fallbacks")
                                    .font(.system(size: 12.5, weight: .medium))
                                Text("Automatically try other providers if preferred ones fail or rate-limit")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("Allow Provider Fallbacks", isOn: $bindable.config.ai.openRouterRouting.allowFallbacks)
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .onChange(of: state.config.ai.openRouterRouting.allowFallbacks) { _, _ in
                                    state.savePreference(\.ai.openRouterRouting.allowFallbacks)
                                }
                        }

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Deny Data Collection (Zero Retention)")
                                    .font(.system(size: 12.5, weight: .medium))
                                Text("Restrict routing to providers that do not retain or train on prompt data")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("Deny Data Collection", isOn: $bindable.config.ai.openRouterRouting.denyDataCollection)
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .onChange(of: state.config.ai.openRouterRouting.denyDataCollection) { _, _ in
                                    state.savePreference(\.ai.openRouterRouting.denyDataCollection)
                                }
                        }

                        if !state.config.ai.openRouterRouting.isDefault {
                            HStack {
                                Spacer()
                                Button("Reset Routing to Default") {
                                    state.config.ai.openRouterRouting = OpenRouterProviderPreferences()
                                    preferredProvidersInput = ""
                                    onlyProvidersInput = ""
                                    ignoredProvidersInput = ""
                                    state.savePreference(\.ai.openRouterRouting)
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                    .padding(.top, 10)
                }
                .font(.system(size: 12.5, weight: .medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .onAppear {
                    preferredProvidersInput = OpenRouterProviderPreferences.formatProviderList(
                        state.config.ai.openRouterRouting.preferredProviders
                    )
                    onlyProvidersInput = OpenRouterProviderPreferences.formatProviderList(
                        state.config.ai.openRouterRouting.onlyProviders
                    )
                    ignoredProvidersInput = OpenRouterProviderPreferences.formatProviderList(
                        state.config.ai.openRouterRouting.ignoredProviders
                    )
                }
            }

            OBDivider()

            OBRow(title: "Provider status", subtitle: state.aiHealth?.message ?? "Check that the provider accepts requests.") {
                Button("Test Connection", systemImage: "network") {
                    Task { await state.verifyAIConnection() }
                }
                .disabled(state.isCheckingAI)
            }
        }
    }

    private var connectionTestSection: some View {
        OBSection("Connection tests") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Button {
                        Task { await state.verifyAIConnection() }
                    } label: {
                        if state.isCheckingAI {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Testing Connection")
                            }
                        } else {
                            Text("Test Connection")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(state.isCheckingAI)

                    Button {
                        Task { await state.verifyDecisionConnection() }
                    } label: {
                        if state.isCheckingDecision {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Testing Decision")
                            }
                        } else {
                            Text("Test Decision")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(state.isCheckingDecision)

                    Spacer()
                }

                if let health = state.aiHealth {
                    OBInlineNotice(
                        message: health.message,
                        tone: health.isConnected ? .positive : .warning
                    )
                }

                if let dHealth = state.decisionHealth {
                    OBInlineNotice(
                        message: dHealth.message,
                        tone: dHealth.isConnected ? .positive : .warning
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private var decisionSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Reasoning & decisions",
            footer: "The decision model assesses actions and can choose reasoning effort. Review action rules in Security."
        ) {
            reasoningControlsBlock

            OBDivider()

            OBFieldGroup(
                label: "Decision Model (risk & action evaluation)",
                badge: DecisionModelClient.isKnownDecisionModel(state.config.ai.riskEvaluatorModel) ? "Decision API" : nil,
                badgeColor: OBColor.info
            ) {
                TextField("liquid/d1.3-ultra", text: $bindable.config.ai.riskEvaluatorModel)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .onChange(of: state.config.ai.riskEvaluatorModel) { _, newValue in
                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            state.config.decisionModel.model = trimmed
                        }
                    }
            }

            OBDivider()

            DisclosureGroup("Advanced Decision Model Settings", isExpanded: $showAdvancedDecision) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Decision API")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Picker("Decision API", selection: $bindable.config.decisionModel.provider) {
                            ForEach(DecisionProviderKind.allCases) { provider in
                                Text(provider.displayName).tag(provider)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                        .onChange(of: state.config.decisionModel.provider) { _, newProvider in
                            state.config.decisionModel.endpointURL = newProvider.defaultEndpoint
                            if state.config.ai.riskEvaluatorModel.isEmpty {
                                state.config.ai.riskEvaluatorModel = newProvider.defaultModel
                                state.config.decisionModel.model = newProvider.defaultModel
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Decision Endpoint")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("https://openrouter.ai/api/alpha/decisions", text: $bindable.config.decisionModel.endpointURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text("Separate Decision API Key (optional)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            if state.hasDecisionKey {
                                OBTag(text: "Saved", tint: OBColor.positive)
                            }
                        }

                        HStack(spacing: 8) {
                            SecureField(
                                state.hasDecisionKey ? "Separate Decision key saved in Keychain" : "Uses primary OpenRouter key by default",
                                text: $decisionAPIKeyInput
                            )
                            .textFieldStyle(.roundedBorder)

                            Button("Save Key") {
                                state.saveSecret(decisionAPIKeyInput, for: .decisionModelAPIKey)
                                decisionAPIKeyInput = ""
                            }
                            .buttonStyle(.bordered)
                            .disabled(decisionAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if state.hasDecisionKey {
                                Button("Remove", role: .destructive) {
                                    state.deleteSecret(for: .decisionModelAPIKey)
                                }
                                .buttonStyle(.bordered).tint(.red)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Confidence Threshold")
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer()
                            Text("\(Int((state.config.decisionModel.confidenceThreshold * 100).rounded()))%")
                                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $bindable.config.decisionModel.confidenceThreshold, in: 0.50...0.99, step: 0.01) {
                            Text("Confidence threshold")
                        }
                        .labelsHidden()
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Use Decision Model for Auto Reasoning")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("Dynamically classify turn complexity and pick reasoning effort in a single forward pass")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("Use Decision Model for Auto Reasoning", isOn: $bindable.config.decisionModel.useForReasoningSelection)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .onChange(of: state.config.decisionModel.useForReasoningSelection) { _, _ in
                                state.savePreference(\.decisionModel.useForReasoningSelection)
                            }
                    }
                }
                .padding(.top, 10)
            }
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var reasoningControlsBlock: some View {
        @Bindable var bindable = state
        let capability = ModelReasoningCapability.detect(
            model: state.config.ai.primaryModel,
            provider: state.config.ai.provider
        )
        let capTint: Color = switch capability {
        case .hybrid: OBColor.positive
        case .alwaysOn: OBColor.info
        case .unsupported: OBColor.warning
        case .unknown: .secondary
        }

        VStack(alignment: .leading, spacing: 0) {
            OBRow(
                title: "Model Reasoning Level",
                subtitle: state.config.ai.reasoning.level.subtitle
            ) {
                Picker("Model Reasoning Level", selection: $bindable.config.ai.reasoning.level) {
                    ForEach(ModelReasoningLevel.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
                .onChange(of: state.config.ai.reasoning.level) { _, _ in
                    state.savePreference(\.ai.reasoning.level)
                }
            }

            HStack(spacing: 8) {
                OBTag(text: capability.badgeLabel, tint: capTint)
                Text(capability.detailDescription)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            if state.config.ai.reasoning.level == .auto {
                OBDivider()

                OBRow(
                    title: "Auto Optimization Goal",
                    subtitle: state.config.ai.reasoning.optimizationGoal.subtitle
                ) {
                    Picker("Auto Optimization Goal", selection: $bindable.config.ai.reasoning.optimizationGoal) {
                        ForEach(ReasoningOptimizationGoal.allCases) { goal in
                            Text(goal.displayName).tag(goal)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                    .onChange(of: state.config.ai.reasoning.optimizationGoal) { _, _ in
                        state.savePreference(\.ai.reasoning.optimizationGoal)
                    }
                }

                if capability.supportsNoReasoning {
                    OBDivider()

                    OBRow(
                        title: "Allow No-Reasoning (Off) on Trivial Turns",
                        subtitle: "Let Auto mode disable thinking completely for greetings, simple lookups, and cost-saving replies"
                    ) {
                        Toggle("Allow No-Reasoning", isOn: $bindable.config.ai.reasoning.allowNoReasoning)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .onChange(of: state.config.ai.reasoning.allowNoReasoning) { _, _ in
                                state.savePreference(\.ai.reasoning.allowNoReasoning)
                            }
                    }
                }

                if let last = state.lastReasoningResolution {
                    OBInlineNotice(
                        message: "Last Auto decision: \(last.compactSummary) — \(last.reason)",
                        tone: .info
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            } else if state.config.ai.reasoning.level == .none && !capability.supportsNoReasoning {
                OBInlineNotice(
                    message: "'\(state.config.ai.primaryModel)' does not support turning reasoning off. OpenBot will automatically clamp Off → Low.",
                    tone: .warning
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
    }

    // MARK: - Prompt Cache & Context Efficiency

    private var promptCacheSection: some View {
        @Bindable var bindable = state
        let snap = state.promptCacheSnapshot
        return OBSection(
            "Prompt Cache & Context Efficiency",
            footer: "Freezes the static system prefix per session, moves volatile timestamps/Task Ledger to the tail, places rolling breakpoints on conversation history (Anthropic, OpenRouter Claude/Gemini) and session cache keys (OpenAI), and uses sorted JSON keys. Check live stats anytime in chat with /usage."
        ) {
            OBRow(
                title: "Stabilize Prompt Cache (Frozen Prefix)",
                subtitle: "Keep static prefix byte-identical within TTL (\(state.config.ai.promptCacheTTLSeconds)s), add rolling history cache breakpoints, and pin OpenAI cache keys"
            ) {
                Toggle("Prompt Cache", isOn: $bindable.config.ai.promptCacheEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.ai.promptCacheEnabled) { _, _ in state.savePreference(\.ai.promptCacheEnabled) }
            }

            OBRow(
                title: "Auto-Prune Old Tool Results",
                subtitle: "Compact heavy older tool outputs (>600 chars) on cold turns without busting active mid-loop prompt caches"
            ) {
                Toggle("Tool Pruning", isOn: $bindable.config.ai.toolResultPruningEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.ai.toolResultPruningEnabled) { _, _ in state.savePreference(\.ai.toolResultPruningEnabled) }
            }

            OBRow(
                title: "Native JSON Schema Tool Calling",
                subtitle: "Use provider-native tools API (OpenRouter / OpenAI / Anthropic) with parallel tool_calls and guaranteed JSON arguments"
            ) {
                Toggle("Native Tool Calling", isOn: $bindable.config.ai.nativeToolCallingEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.ai.nativeToolCallingEnabled) { _, _ in state.savePreference(\.ai.nativeToolCallingEnabled) }
            }

            OBRow(
                title: "Two-Tier Background Triage",
                subtitle: "Run routine Proactive Companion scans on the fast Background model (\(state.config.ai.backgroundModel)) and escalate urgent/primary directives to Primary"
            ) {
                Toggle("Two-Tier Triage", isOn: $bindable.config.ai.useBackgroundModelForCompanionTriage)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.ai.useBackgroundModelForCompanionTriage) { _, _ in state.savePreference(\.ai.useBackgroundModelForCompanionTriage) }
            }

            OBRow(
                title: "Background Scan Safety Ceiling",
                subtitle: "Soft spend limit ($\(String(format: "%.2f", state.config.ai.backgroundScanMaxCostUSD))) and token limit (\(state.config.ai.backgroundScanMaxTokens)) per autonomous scan"
            ) {
                HStack(spacing: 8) {
                    Stepper(
                        "$\(String(format: "%.2f", state.config.ai.backgroundScanMaxCostUSD))",
                        value: $bindable.config.ai.backgroundScanMaxCostUSD,
                        in: 0.05...2.00,
                        step: 0.05
                    )
                    .frame(width: 120)
                    .onChange(of: state.config.ai.backgroundScanMaxCostUSD) { _, _ in state.savePreference(\.ai.backgroundScanMaxCostUSD) }
                }
            }

            OBRow(
                title: "Allow Agent Config Proposals",
                subtitle: "Let the agent propose AI routing or Companion tuning changes (always subject to your Permission Preset / approval)"
            ) {
                Toggle("Agent Config Proposals", isOn: $bindable.config.ai.allowAgentConfigProposals)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.ai.allowAgentConfigProposals) { _, _ in state.savePreference(\.ai.allowAgentConfigProposals) }
            }

            OBRow(
                title: "Live Session Efficiency",
                subtitle: {
                    let providerPct = snap.providerPromptTokens > 0
                        ? "Provider cache hit: \(String(format: "%.1f", snap.providerTokenHitRatePercent))% (\(snap.providerCachedTokens)/\(snap.providerPromptTokens) tok)"
                        : "Cached tokens: \(snap.providerCachedTokens)"
                    return "Prefix hits: \(snap.cacheHits)/\(snap.cacheHits + snap.cacheMisses) (\(String(format: "%.0f", snap.hitRatePercent))%) · \(providerPct) · Pruned: \(snap.prunedToolMessagesCount)"
                }()
            ) {
                Button("Reset Prefix") {
                    state.invalidatePromptCache()
                }
                .buttonStyle(.bordered).controlSize(.small)
            }
        }
    }

    // MARK: - Quick Response Test

    private var quickTestSection: some View {
        @Bindable var bindable = state
        return OBSection("Quick Response Test") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Enter a test prompt...", text: $bindable.testPromptInput)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        Task { await state.runTestChatPrompt() }
                    } label: {
                        if state.isRunningTestPrompt {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Sending")
                            }
                        } else {
                            Text("Send Prompt")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(state.isRunningTestPrompt || state.testPromptInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !state.testPromptReply.isEmpty {
                    Text(state.testPromptReply)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                .fill(OBColor.surfaceSubtle(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                        )
                }
            }
            .padding(16)
        }
    }

    // MARK: - Realtime Voice Calls

    private var realtimeVoiceSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Realtime Voice Calls",
            footer: "Use OpenRouter for text reasoning while connecting xAI Grok Realtime or OpenAI Realtime with its own key strictly for live voice calls.",
            trailing: {
                if state.config.realtimeVoice.enabled {
                    OBTag(
                        text: state.realtimeValidation.isReady ? "Ready" : "Incomplete",
                        tint: state.realtimeValidation.isReady ? OBColor.positive : OBColor.warning
                    )
                }
            }
        ) {
            OBRow(
                title: "Enable Voice Calls",
                subtitle: "Realtime WebSocket audio or modular STT → AI Model → TTS pipeline. Switch anytime in chat with /voice call."
            ) {
                Toggle("Enable Voice Calls", isOn: $bindable.config.realtimeVoice.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: state.config.realtimeVoice.enabled) { _, _ in
                        state.refreshRealtimeValidation()
                    }
            }

            if state.config.realtimeVoice.enabled {
                OBDivider()

                OBRow(
                    title: "Call Architecture Mode",
                    subtitle: "Choose native Realtime audio or the alternative STT → AI → TTS pipeline"
                ) {
                    Picker("Call Architecture Mode", selection: $bindable.config.realtimeVoice.callMode) {
                        ForEach(VoiceCallMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 280)
                    .onChange(of: state.config.realtimeVoice.callMode) { _, _ in
                        state.savePreference(\.realtimeVoice.callMode)
                        state.refreshRealtimeValidation()
                    }
                }

                if state.config.realtimeVoice.callMode == .sttModelTTS {
                    OBDivider()

                    OBRow(
                        title: "Pipeline STT Engine",
                        subtitle: "TinyASR streams with built-in Silero VAD & end-of-turn detection"
                    ) {
                        Picker("Pipeline STT", selection: $bindable.config.realtimeVoice.pipeline.sttEngine) {
                            ForEach(VoiceCallSTTEngine.allCases) { engine in
                                Text(engine.displayName).tag(engine)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 280)
                        .onChange(of: state.config.realtimeVoice.pipeline.sttEngine) { _, _ in
                            state.refreshRealtimeValidation()
                        }
                    }

                    OBDivider()

                    OBFieldGroup(label: "Pipeline AI Model Override (optional — blank uses Primary AI Model)") {
                        TextField(state.config.ai.primaryModel, text: $bindable.config.realtimeVoice.pipeline.aiModelOverride)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                    }

                    OBDivider()

                    OBRow(
                        title: "TTS Provider",
                        subtitle: "Synthesizes agent replies into 48 kHz Telegram VoIP audio"
                    ) {
                        Picker("TTS Provider", selection: $bindable.config.realtimeVoice.pipeline.ttsProvider) {
                            ForEach(VoiceTTSProvider.allCases) { provider in
                                Text(provider.displayName).tag(provider)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 280)
                        .onChange(of: state.config.realtimeVoice.pipeline.ttsProvider) { _, newProvider in
                            if !newProvider.defaultEndpoint.isEmpty {
                                state.config.realtimeVoice.pipeline.ttsEndpointURL = newProvider.defaultEndpoint
                            }
                            state.config.realtimeVoice.pipeline.ttsModel = newProvider.defaultModel
                            state.config.realtimeVoice.pipeline.ttsVoice = newProvider.defaultVoices.first ?? "auto"
                            state.refreshRealtimeValidation()
                        }
                    }

                    OBDivider()

                    if state.config.realtimeVoice.pipeline.ttsProvider == .macOSSay {
                        OBRow(title: "macOS Voice", subtitle: "\"auto\" picks Milena for Russian and Samantha for English") {
                            Picker("macOS Voice", selection: $bindable.config.realtimeVoice.pipeline.ttsVoice) {
                                ForEach(VoiceTTSProvider.macOSSay.defaultVoices, id: \.self) { voice in
                                    Text(voice).tag(voice)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 180)
                        }

                        OBDivider()

                        OBRow(title: "Speech Rate") {
                            Stepper(
                                "\(state.config.realtimeVoice.pipeline.ttsSpeechRate) WPM",
                                value: $bindable.config.realtimeVoice.pipeline.ttsSpeechRate,
                                in: 110...280,
                                step: 10
                            )
                            .font(.system(size: 13).monospacedDigit())
                        }
                    } else {
                        HStack(alignment: .top, spacing: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("TTS Endpoint URL")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                TextField(
                                    state.config.realtimeVoice.pipeline.ttsProvider.defaultEndpoint,
                                    text: $bindable.config.realtimeVoice.pipeline.ttsEndpointURL
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5, design: .monospaced))
                            }
                            .frame(maxWidth: .infinity)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(state.config.realtimeVoice.pipeline.ttsProvider == .fishAudio ? "Fish Audio Model (header)" : "TTS Model")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                TextField(
                                    state.config.realtimeVoice.pipeline.ttsProvider.defaultModel,
                                    text: $bindable.config.realtimeVoice.pipeline.ttsModel
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12.5, design: .monospaced))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)

                        OBDivider()

                        OBFieldGroup(
                            label: state.config.realtimeVoice.pipeline.ttsProvider == .fishAudio
                                ? "Fish Audio Reference ID (optional voice model ID)"
                                : "TTS Voice"
                        ) {
                            TextField(
                                state.config.realtimeVoice.pipeline.ttsProvider == .fishAudio
                                    ? "Leave \"default\" or paste a Fish Audio reference_id"
                                    : "alloy / af_heart",
                                text: $bindable.config.realtimeVoice.pipeline.ttsVoice
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                        }

                        OBDivider()

                        OBFieldGroup(
                            label: state.config.realtimeVoice.pipeline.ttsProvider == .fishAudio
                                ? "Fish Audio API Key (macOS Keychain)"
                                : "TTS API Key (optional — macOS Keychain)",
                            badge: state.hasVoiceTTSKey ? "Saved" : nil,
                            badgeColor: OBColor.positive
                        ) {
                            HStack(spacing: 8) {
                                SecureField(
                                    state.hasVoiceTTSKey
                                        ? "Dedicated TTS key saved in Keychain"
                                        : (state.config.realtimeVoice.pipeline.ttsProvider == .fishAudio
                                            ? "Paste your Fish Audio API key (fish.audio)"
                                            : "Optional (falls back to AI/Realtime key)"),
                                    text: $ttsAPIKeyInput
                                )
                                .textFieldStyle(.roundedBorder)

                                Button("Save Key") {
                                    state.saveSecret(ttsAPIKeyInput, for: .voiceTTSAPIKey)
                                    ttsAPIKeyInput = ""
                                }
                                .buttonStyle(.bordered)
                                .disabled(ttsAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                if state.hasVoiceTTSKey {
                                    Button("Remove", role: .destructive) {
                                        state.deleteSecret(for: .voiceTTSAPIKey)
                                    }
                                    .buttonStyle(.bordered).tint(.red)
                                }
                            }
                        }
                    }

                    OBDivider()

                    OBRow(title: "Barge-In (Interrupt Agent Speech)", subtitle: "Stop TTS playback immediately when you start speaking") {
                        Toggle("Barge-In", isOn: $bindable.config.realtimeVoice.pipeline.bargeInEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                } else {
                OBDivider()

                OBRow(title: "Call Provider") {
                    Picker("Call Provider", selection: $bindable.config.realtimeVoice.provider) {
                        ForEach(RealtimeVoiceProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                    .onChange(of: state.config.realtimeVoice.provider) { _, newProvider in
                        state.config.realtimeVoice.endpointURL = newProvider.defaultEndpoint
                        state.config.realtimeVoice.model = newProvider.defaultModel
                        state.config.realtimeVoice.voice = newProvider.defaultVoices.first ?? "default"
                        state.refreshRealtimeValidation()
                    }
                }

                OBDivider()

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("WebSocket Endpoint")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("wss://...", text: $bindable.config.realtimeVoice.endpointURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                    }
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Realtime Model")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("Model ID", text: $bindable.config.realtimeVoice.model)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                OBDivider()

                OBRow(title: "Voice") {
                    Picker("Voice", selection: $bindable.config.realtimeVoice.voice) {
                        ForEach(state.config.realtimeVoice.provider.defaultVoices, id: \.self) { voice in
                            Text(voice).tag(voice)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                OBDivider()

                OBFieldGroup(
                    label: "Realtime API Key (macOS Keychain)",
                    badge: state.hasRealtimeKey ? "Saved" : nil,
                    badgeColor: OBColor.positive
                ) {
                    HStack(spacing: 8) {
                        SecureField(
                            state.hasRealtimeKey ? "Separate Realtime key saved in Keychain" : "Call provider API key (xAI / OpenAI)",
                            text: $realtimeAPIKeyInput
                        )
                        .textFieldStyle(.roundedBorder)

                        Button("Save Key") {
                            state.saveSecret(realtimeAPIKeyInput, for: .realtimeVoiceAPIKey)
                            realtimeAPIKeyInput = ""
                        }
                        .buttonStyle(.bordered)
                        .disabled(realtimeAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if state.hasRealtimeKey {
                            Button("Remove", role: .destructive) {
                                state.deleteSecret(for: .realtimeVoiceAPIKey)
                            }
                            .buttonStyle(.bordered).tint(.red)
                        }
                    }
                }
                }

                OBDivider()

                OBRow(title: "Escalation Policy") {
                    Picker("Escalation Policy", selection: $bindable.config.realtimeVoice.escalationPolicy) {
                        ForEach(CallEscalationPolicy.allCases) { policy in
                            Text(policy.displayName).tag(policy)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }

                if state.config.realtimeVoice.escalationPolicy == .messageThenCallIfUrgent {
                    OBDivider()

                    OBRow(title: "Call if no reply after") {
                        Stepper(
                            "\(state.config.realtimeVoice.escalationDelayMinutes) min",
                            value: $bindable.config.realtimeVoice.escalationDelayMinutes,
                            in: 1...120
                        )
                        .font(.system(size: 13).monospacedDigit())
                    }
                }

                OBDivider()

                OBRow(title: "Quiet Hours", subtitle: "Suppress non-critical outgoing calls overnight") {
                    Toggle("Quiet Hours", isOn: $bindable.config.realtimeVoice.quietHours.enabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                if state.config.realtimeVoice.quietHours.enabled {
                    OBDivider()

                    OBRow(title: "Quiet Window") {
                        HStack(spacing: 16) {
                            Stepper(
                                "From \(state.config.realtimeVoice.quietHours.startHour):00",
                                value: $bindable.config.realtimeVoice.quietHours.startHour,
                                in: 0...23
                            )
                            Stepper(
                                "Until \(state.config.realtimeVoice.quietHours.endHour):00",
                                value: $bindable.config.realtimeVoice.quietHours.endHour,
                                in: 0...23
                            )
                        }
                        .font(.system(size: 13).monospacedDigit())
                    }

                    OBDivider()

                    OBRow(title: "Allow critical calls during quiet hours") {
                        Toggle("Allow critical calls", isOn: $bindable.config.realtimeVoice.quietHours.allowCriticalCalls)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }

                OBDivider()

                OBInlineNotice(
                    message: state.realtimeValidation.summary,
                    tone: state.realtimeValidation.isReady ? .positive : .info
                )
                .padding(16)
            }
        }
    }
}
