import Foundation

public enum CallDecision: Equatable, Sendable {
    case allowCall(reason: String)
    case deferToSilentMessage(reason: String)
    case disabled(reason: String)
}

public struct RealtimeValidationResult: Equatable, Sendable {
    public let isReady: Bool
    public let summary: String
    public let warnings: [String]

    public init(isReady: Bool, summary: String, warnings: [String] = []) {
        self.isReady = isReady
        self.summary = summary
        self.warnings = warnings
    }
}

/// Manages configuration and rules for proactive voice calls — both native low-latency
/// Realtime WebSocket calls (xAI / OpenAI / Gemini Live) and the alternative
/// STT → AI Model → TTS pipeline mode (TinyASR + OpenBot AI + macOS/OpenAI/MLX TTS).
public final class RealtimeVoiceService: Sendable {
    public init() {}

    public func validate(
        config: RealtimeVoiceConfig,
        hasAPIKey: Bool,
        hasAIKey: Bool = true,
        hasTTSKey: Bool = false,
        sttEnvironment: LocalSTTEnvironmentStatus? = nil,
        aiProvider: AIProviderKind = .openRouter
    ) -> RealtimeValidationResult {
        guard config.enabled else {
            return RealtimeValidationResult(
                isReady: false,
                summary: "Voice calls are disabled."
            )
        }

        return validateMode(
            config.callMode,
            config: config,
            hasRealtimeKey: hasAPIKey,
            hasAIKey: hasAIKey,
            hasTTSKey: hasTTSKey,
            sttEnvironment: sttEnvironment,
            aiProvider: aiProvider
        )
    }

    public func validateMode(
        _ mode: VoiceCallMode,
        config: RealtimeVoiceConfig,
        hasRealtimeKey: Bool,
        hasAIKey: Bool = true,
        hasTTSKey: Bool = false,
        sttEnvironment: LocalSTTEnvironmentStatus? = nil,
        aiProvider: AIProviderKind = .openRouter
    ) -> RealtimeValidationResult {
        switch mode {
        case .realtimeNative:
            return validateRealtimeNative(config: config, hasAPIKey: hasRealtimeKey)
        case .sttModelTTS:
            return validatePipeline(
                config: config,
                hasAIKey: hasAIKey,
                hasTTSKey: hasTTSKey,
                hasRealtimeKey: hasRealtimeKey,
                sttEnvironment: sttEnvironment,
                aiProvider: aiProvider
            )
        }
    }

    private func validateRealtimeNative(config: RealtimeVoiceConfig, hasAPIKey: Bool) -> RealtimeValidationResult {
        var warnings: [String] = []
        guard let url = URL(string: config.endpointURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "wss" || scheme == "ws" else {
            return RealtimeValidationResult(
                isReady: false,
                summary: "Realtime call endpoint must start with wss:// or ws://."
            )
        }

        if scheme == "ws" && url.host != "localhost" && url.host != "127.0.0.1" {
            warnings.append("Using unencrypted ws:// for a remote host — wss:// is recommended.")
        }

        if config.provider != .customWebSocket && !hasAPIKey {
            return RealtimeValidationResult(
                isReady: false,
                summary: "Add a dedicated API key for \(config.provider.displayName) (stored in Keychain).",
                warnings: warnings
            )
        }

        if config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            warnings.append("Realtime model is not specified.")
        }

        return RealtimeValidationResult(
            isReady: true,
            summary: "\(config.provider.displayName) is ready (voice: \(config.voice), model: \(config.model)).",
            warnings: warnings
        )
    }

    private func validatePipeline(
        config: RealtimeVoiceConfig,
        hasAIKey: Bool,
        hasTTSKey: Bool,
        hasRealtimeKey: Bool,
        sttEnvironment: LocalSTTEnvironmentStatus?,
        aiProvider: AIProviderKind
    ) -> RealtimeValidationResult {
        var warnings: [String] = []
        let pipe = config.pipeline

        // 1. Check STT readiness
        if let env = sttEnvironment {
            if !env.isReadyToTranscribe {
                return RealtimeValidationResult(
                    isReady: false,
                    summary: "Pipeline call mode requires a local STT engine (install TinyASR or Parakeet MLX in Voice STT settings)."
                )
            }
            if pipe.sttEngine == .tinyASRStreaming && !env.isTinyASRReady {
                warnings.append("TinyASR streaming library is not built yet — calls will fall back to file-based local STT.")
            }
        }

        // 2. Check AI model credentials (Ollama needs no API key)
        if aiProvider != .ollama && !hasAIKey {
            return RealtimeValidationResult(
                isReady: false,
                summary: "Configure your primary AI provider API key (\(aiProvider.displayName)) to use STT → AI → TTS calls.",
                warnings: warnings
            )
        }

        // 3. Check TTS backend readiness
        switch pipe.ttsProvider {
        case .macOSSay:
            break // Built into macOS at /usr/bin/say
        case .fishAudio:
            guard let url = URL(string: pipe.ttsEndpointURL),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else {
                return RealtimeValidationResult(
                    isReady: false,
                    summary: "Fish Audio TTS endpoint URL must start with https:// or http://.",
                    warnings: warnings
                )
            }
            let isLocalHost = url.host == "localhost" || url.host == "127.0.0.1"
            if !isLocalHost && !hasTTSKey {
                return RealtimeValidationResult(
                    isReady: false,
                    summary: "Add your Fish Audio API key in Keychain (TTS API Key) under AI & Calls.",
                    warnings: warnings
                )
            }
        case .openAICompatible, .localMLXTTS:
            guard let url = URL(string: pipe.ttsEndpointURL),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else {
                return RealtimeValidationResult(
                    isReady: false,
                    summary: "TTS endpoint URL must start with https:// or http://.",
                    warnings: warnings
                )
            }
            let isLocalHost = url.host == "localhost" || url.host == "127.0.0.1"
            if !isLocalHost && !hasTTSKey && !hasRealtimeKey && !hasAIKey {
                return RealtimeValidationResult(
                    isReady: false,
                    summary: "Add a TTS API key (or OpenAI/AI key) in Keychain for \(pipe.ttsProvider.displayName).",
                    warnings: warnings
                )
            }
        }

        let modelLabel = pipe.aiModelOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Primary AI model"
            : pipe.aiModelOverride
        return RealtimeValidationResult(
            isReady: true,
            summary: "STT → AI → TTS pipeline ready (\(pipe.sttEngine == .tinyASRStreaming ? "TinyASR" : "Local STT") → \(modelLabel) → \(pipe.ttsProvider.displayName)).",
            warnings: warnings
        )
    }

    /// Decides whether the proactive agent can place a call right now based on quiet hours and escalation policy.
    public func evaluateProactiveCall(
        config: RealtimeVoiceConfig,
        isUrgent: Bool,
        currentHour: Int,
        minutesSinceUnansweredMessage: Int = 0
    ) -> CallDecision {
        guard config.enabled else {
            return .disabled(reason: "Realtime voice calls module is disabled.")
        }

        if config.escalationPolicy == .messageOnly {
            return .deferToSilentMessage(reason: "Escalation policy is set to text messages only.")
        }

        if config.quietHours.isQuiet(atHour: currentHour) {
            if isUrgent && config.quietHours.allowCriticalCalls {
                return .allowCall(reason: "Critical event allowed to bypass quiet hours.")
            }
            return .deferToSilentMessage(reason: "Quiet hours are active (\(config.quietHours.startHour):00–\(config.quietHours.endHour):00).")
        }

        switch config.escalationPolicy {
        case .messageOnly:
            return .deferToSilentMessage(reason: "Messages only.")
        case .directCallForUrgent:
            if isUrgent {
                return .allowCall(reason: "Urgent event — immediate call permitted.")
            }
            return .deferToSilentMessage(reason: "Non-urgent event — a message is sufficient.")
        case .messageThenCallIfUrgent:
            guard isUrgent else {
                return .deferToSilentMessage(reason: "Non-urgent event — sending a text message.")
            }
            if minutesSinceUnansweredMessage >= config.escalationDelayMinutes {
                return .allowCall(reason: "No reply for \(minutesSinceUnansweredMessage) min — escalating to a call.")
            }
            return .deferToSilentMessage(reason: "Text first; will call in \(config.escalationDelayMinutes - minutesSinceUnansweredMessage) min if unanswered.")
        }
    }
}
