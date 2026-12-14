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
}
