import Foundation

/// Shared by the native function registry and the legacy text dispatcher.
/// Public reads belong to commitment preparation, outside general-purpose model tools.
public enum BackgroundReadPolicy {
    public static let tools: Set<String> = ["PRIMARY_TG", "CONNECTOR_QUERY", "LOOP_LIST", "TASK_LEDGER"]

    public static func permits(_ tag: String, payload: String, config: ProactiveCompanionConfig) -> Bool {
        guard config.enabled else { return false }
        switch tag.uppercased() {
        case "PRIMARY_TG":
            guard config.scanPrimaryTelegram, let query = PrimaryTelegramQuery.parse(payload) else { return false }
            return query.action != .transcribeVoice && !query.transcribeVoice
        case "CONNECTOR_QUERY":
            guard config.scanPersonalConnectors, let action = try? PersonalConnectorsPlugin.parseAgentQuery(payload) else { return false }
            switch action {
            case .mail, .calendar, .notes: return true
            default: return false
            }
        case "TASK_LEDGER":
            if case .success(.list) = TaskLedgerToolAction.parse(from: payload) { return true }
            return false
        case "LOOP_LIST": return true
        default: return false
        }
    }

    public static func denialReason(_ tag: String, payload: String, config: ProactiveCompanionConfig) -> String {
        if config.enabled,
           config.scanPrimaryTelegram,
           tag.uppercased() == "PRIMARY_TG",
           let query = PrimaryTelegramQuery.parse(payload),
           query.action == .transcribeVoice || query.transcribeVoice {
            return "[READ_ONLY] Voice transcription is disabled in background scans. Retry PRIMARY_TG with transcribe_voice=false to read text messages."
        }
        return "[READ_ONLY] Tool unavailable in background. Report only verified facts or stay silent."
    }
}
