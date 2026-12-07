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

/// Manages configuration and rules for proactive Realtime voice calls
/// (separate from the primary OpenRouter text model).
public final class RealtimeVoiceService: Sendable {
    public init() {}

    public func validate(config: RealtimeVoiceConfig, hasAPIKey: Bool) -> RealtimeValidationResult {
        guard config.enabled else {
            return RealtimeValidationResult(
                isReady: false,
                summary: "Realtime voice calls are disabled."
            )
        }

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
