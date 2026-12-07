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

/// Управляет конфигурацией и правилами проактивных Realtime-звонков
/// (раздельно от основной текстовой модели OpenRouter).
public final class RealtimeVoiceService: Sendable {
    public init() {}

    public func validate(config: RealtimeVoiceConfig, hasAPIKey: Bool) -> RealtimeValidationResult {
        guard config.enabled else {
            return RealtimeValidationResult(
                isReady: false,
                summary: "Голосовые Realtime-звонки выключены."
            )
        }

        var warnings: [String] = []
        guard let url = URL(string: config.endpointURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "wss" || scheme == "ws" else {
            return RealtimeValidationResult(
                isReady: false,
                summary: "Endpoint для Realtime-звонков должен начинаться с wss:// или ws://."
            )
        }

        if scheme == "ws" && url.host != "localhost" && url.host != "127.0.0.1" {
            warnings.append("Используется незашифрованный ws:// для удалённого хоста — рекомендуется wss://.")
        }

        if config.provider != .customWebSocket && !hasAPIKey {
            return RealtimeValidationResult(
                isReady: false,
                summary: "Добавьте отдельный API-ключ для \(config.provider.displayName) (хранится в Keychain).",
                warnings: warnings
            )
        }

        if config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            warnings.append("Не указана модель Realtime.")
        }

        return RealtimeValidationResult(
            isReady: true,
            summary: "\(config.provider.displayName) готов к работе (голос: \(config.voice), модель: \(config.model)).",
            warnings: warnings
        )
    }

    /// Решает, может ли проактивный агент позвонить прямо сейчас с учётом «тихих часов» и политики эскалации.
    public func evaluateProactiveCall(
        config: RealtimeVoiceConfig,
        isUrgent: Bool,
        currentHour: Int,
        minutesSinceUnansweredMessage: Int = 0
    ) -> CallDecision {
        guard config.enabled else {
            return .disabled(reason: "Модуль Realtime-звонков отключён.")
        }

        if config.escalationPolicy == .messageOnly {
            return .deferToSilentMessage(reason: "Выбран режим «только текстовые сообщения».")
        }

        if config.quietHours.isQuiet(atHour: currentHour) {
            if isUrgent && config.quietHours.allowCriticalCalls {
                return .allowCall(reason: "Критическое событие с разрешением пробивать тихие часы.")
            }
            return .deferToSilentMessage(reason: "Сейчас тихие часы (\(config.quietHours.startHour):00–\(config.quietHours.endHour):00).")
        }

        switch config.escalationPolicy {
        case .messageOnly:
            return .deferToSilentMessage(reason: "Только сообщения.")
        case .directCallForUrgent:
            if isUrgent {
                return .allowCall(reason: "Срочное событие — разрешён немедленный звонок.")
            }
            return .deferToSilentMessage(reason: "Событие не срочное — достаточно сообщения.")
        case .messageThenCallIfUrgent:
            guard isUrgent else {
                return .deferToSilentMessage(reason: "Несрочное событие — отправляем текст.")
            }
            if minutesSinceUnansweredMessage >= config.escalationDelayMinutes {
                return .allowCall(reason: "Нет ответа \(minutesSinceUnansweredMessage) мин — эскалация в звонок.")
            }
            return .deferToSilentMessage(reason: "Сначала текст; звонок через \(config.escalationDelayMinutes - minutesSinceUnansweredMessage) мин при отсутствии ответа.")
        }
    }
}
