import Foundation

// MARK: - Self-Healing Doctor Models

public enum DoctorSubsystem: String, Codable, CaseIterable, Equatable, Sendable, Identifiable {
    case all
    case telegramDaemon = "telegram_daemon"
    case primaryTelegram = "primary_tg"
    case agentVM = "vm"
    case connectors
    case memoryVault = "memory"
    case eventBus = "event_bus"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: "All Subsystems"
        case .telegramDaemon: "Secondary Telegram Daemon"
        case .primaryTelegram: "Primary Telegram Worker"
        case .agentVM: "Linux Agent VM"
        case .connectors: "Personal Connectors"
        case .memoryVault: "Obsidian Memory Vault"
        case .eventBus: "Event Trigger Bus"
        }
    }

    public static func parse(_ raw: String?) -> DoctorSubsystem {
        let norm = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "telegram", "telegram_daemon", "daemon", "secondary_tg":
            return .telegramDaemon
        case "primary_tg", "primary_telegram", "primary":
            return .primaryTelegram
        case "vm", "agent_vm", "linux_vm":
            return .agentVM
        case "connectors", "connector", "mail", "calendar":
            return .connectors
        case "memory", "vault", "memory_vault", "obsidian":
            return .memoryVault
        case "event_bus", "events", "triggers":
            return .eventBus
        default:
            return .all
        }
    }
}

public enum DoctorCheckStatus: String, Codable, Equatable, Sendable {
    case healthy
    case degraded
    case broken
    case disabled

    public var badge: String {
        switch self {
        case .healthy: "OK"
        case .degraded: "DEGRADED"
        case .broken: "BROKEN"
        case .disabled: "DISABLED"
        }
    }
}

public struct DoctorCheckResult: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let subsystem: DoctorSubsystem
    public let status: DoctorCheckStatus
    public let summary: String
    public let repairAttempted: Bool
    public let repairSucceeded: Bool
    public let repairNote: String?
    public let shouldNotifyOwner: Bool

    public init(
        subsystem: DoctorSubsystem,
        status: DoctorCheckStatus,
        summary: String,
        repairAttempted: Bool = false,
        repairSucceeded: Bool = false,
        repairNote: String? = nil,
        shouldNotifyOwner: Bool = false
    ) {
        self.id = subsystem.rawValue
        self.subsystem = subsystem
        self.status = status
        self.summary = summary
        self.repairAttempted = repairAttempted
        self.repairSucceeded = repairSucceeded
        self.repairNote = repairNote
        self.shouldNotifyOwner = shouldNotifyOwner
    }
}

public struct DoctorReport: Codable, Equatable, Sendable {
    public let checkedAt: Date
    public let results: [DoctorCheckResult]

    public var overallHealthy: Bool {
        results.allSatisfy { $0.status == .healthy || $0.status == .disabled }
    }

    public var ownerAlertCandidates: [DoctorCheckResult] {
        results.filter { $0.shouldNotifyOwner && ($0.status == .broken || $0.status == .degraded) }
    }

    public init(checkedAt: Date = Date(), results: [DoctorCheckResult]) {
        self.checkedAt = checkedAt
        self.results = results
    }

    public func formatForAgent() -> String {
        let header = "[DOCTOR_REPORT overall=\(overallHealthy ? "healthy" : "issues_detected") subsystems=\(results.count)]"
        let lines = results.map { r -> String in
            var line = "• \(r.subsystem.displayName) [\(r.status.badge)]: \(r.summary)"
            if r.repairAttempted {
                line += " | repair=\(r.repairSucceeded ? "succeeded" : "failed")"
                if let note = r.repairNote, !note.isEmpty {
                    line += " (\(note))"
                }
            }
            if r.shouldNotifyOwner {
                line += " [NOTIFY_OWNER]"
            }
            return line
        }
        return ([header] + lines).joined(separator: "\n")
    }
}

public struct DoctorSubsystemHandler: Sendable {
    public let diagnose: @Sendable () async -> DoctorCheckResult
    public let repair: @Sendable () async -> DoctorCheckResult

    public init(
        diagnose: @escaping @Sendable () async -> DoctorCheckResult,
        repair: @escaping @Sendable () async -> DoctorCheckResult
    ) {
        self.diagnose = diagnose
        self.repair = repair
    }
}

/// Self-healing system diagnostics and automated repair coordinator.
/// Allows both the agent (via `doctor` tool) and background health monitors to inspect and fix
/// broken subsystems (Telegram daemon, Primary TG worker, Linux VM, Connectors, Vault, Event Bus)
/// and escalate unrecoverable issues to the owner.
public actor SystemDoctorService {
    private var handlers: [DoctorSubsystem: DoctorSubsystemHandler] = [:]
    private var lastReport: DoctorReport?
    private var consecutiveFailures: [DoctorSubsystem: Int] = [:]

    public init() {}

    public func register(subsystem: DoctorSubsystem, handler: DoctorSubsystemHandler) {
        guard subsystem != .all else { return }
        handlers[subsystem] = handler
    }

    public func latestReport() -> DoctorReport? {
        lastReport
    }

    public func run(action: String, target: DoctorSubsystem = .all) async -> DoctorReport {
        let normalizedAction = action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let shouldRepair = normalizedAction == "repair" || normalizedAction == "fix" || normalizedAction == "heal"

        let targetSubsystems: [DoctorSubsystem] = target == .all
            ? DoctorSubsystem.allCases.filter { $0 != .all && handlers[$0] != nil }
            : [target]

        var results: [DoctorCheckResult] = []
        for sub in targetSubsystems {
            guard let handler = handlers[sub] else {
                results.append(DoctorCheckResult(
                    subsystem: sub,
                    status: .disabled,
                    summary: "No diagnostic handler registered for \(sub.displayName)."
                ))
                continue
            }

            let diag = await handler.diagnose()
            if shouldRepair && (diag.status == .broken || diag.status == .degraded) {
                let repaired = await handler.repair()
                if repaired.status == .healthy {
                    consecutiveFailures[sub] = 0
                } else {
                    consecutiveFailures[sub, default: 0] += 1
                }
                let escalate = repaired.shouldNotifyOwner || (consecutiveFailures[sub, default: 0] >= 2 && repaired.status == .broken)
                results.append(DoctorCheckResult(
                    subsystem: sub,
                    status: repaired.status,
                    summary: repaired.summary,
                    repairAttempted: true,
                    repairSucceeded: repaired.status == .healthy,
                    repairNote: repaired.repairNote,
                    shouldNotifyOwner: escalate
                ))
            } else {
                if diag.status == .healthy || diag.status == .disabled {
                    consecutiveFailures[sub] = 0
                } else {
                    consecutiveFailures[sub, default: 0] += 1
                }
                results.append(diag)
            }
        }

        let report = DoctorReport(checkedAt: Date(), results: results)
        lastReport = report
        return report
    }
}
