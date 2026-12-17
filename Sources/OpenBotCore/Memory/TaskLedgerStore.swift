import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

// MARK: - Models

public enum TaskLedgerStatus: String, Codable, CaseIterable, Sendable, Identifiable {
    case open = "open"
    case inProgress = "in_progress"
    case waiting = "waiting"
    case done = "done"
    case cancelled = "cancelled"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .open: "Open"
        case .inProgress: "In Progress"
        case .waiting: "Waiting"
        case .done: "Done"
        case .cancelled: "Cancelled"
        }
    }

    public var isActive: Bool {
        switch self {
        case .open, .inProgress, .waiting: return true
        case .done, .cancelled: return false
        }
    }
}

public enum TaskLedgerPriority: String, Codable, CaseIterable, Sendable, Identifiable {
    case low = "low"
    case normal = "normal"
    case high = "high"
    case urgent = "urgent"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .low: "Low"
        case .normal: "Normal"
        case .high: "High"
        case .urgent: "Urgent"
        }
    }

    public var sortRank: Int {
        switch self {
        case .urgent: 0
        case .high: 1
        case .normal: 2
        case .low: 3
        }
    }
}

public enum TaskLedgerDirection: String, Codable, CaseIterable, Sendable, Identifiable {
    case ownerCommitment = "owner_commitment"
    case waitingOnOther = "waiting_on_other"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ownerCommitment: "My Promise"
        case .waitingOnOther: "Waiting On"
        }
    }
}

public struct TaskLedgerItem: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var title: String
    public var details: String
    public var status: TaskLedgerStatus
    public var priority: TaskLedgerPriority
    public var direction: TaskLedgerDirection
    public var counterparty: String?
    public var source: String
    public var chatID: String?
    public var loopID: String?
    public var dueAt: Date?
    public let createdAt: Date
    public var updatedAt: Date
    public var completedAt: Date?

    public init(
        id: String = "task-\(UUID().uuidString.prefix(8).lowercased())",
        title: String,
        details: String = "",
        status: TaskLedgerStatus = .open,
        priority: TaskLedgerPriority = .normal,
        direction: TaskLedgerDirection = .ownerCommitment,
        counterparty: String? = nil,
        source: String = "chat",
        chatID: String? = nil,
        loopID: String? = nil,
        dueAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.details = details
        self.status = status
        self.priority = priority
        self.direction = direction
        self.counterparty = counterparty
        self.source = source
        self.chatID = chatID
        self.loopID = loopID
        self.dueAt = dueAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.completedAt = completedAt
    }

    public var isOverdue: Bool {
        guard status.isActive, let dueAt else { return false }
        return dueAt < Date()
    }
}

public struct TaskLedgerStats: Equatable, Sendable {
    public let openCount: Int
    public let inProgressCount: Int
    public let waitingCount: Int
    public let doneCount: Int
    public let cancelledCount: Int
    public let overdueCount: Int

    public var activeCount: Int {
        openCount + inProgressCount + waitingCount
    }

    public init(
        openCount: Int = 0,
        inProgressCount: Int = 0,
        waitingCount: Int = 0,
        doneCount: Int = 0,
        cancelledCount: Int = 0,
        overdueCount: Int = 0
    ) {
        self.openCount = openCount
        self.inProgressCount = inProgressCount
        self.waitingCount = waitingCount
        self.doneCount = doneCount
        self.cancelledCount = cancelledCount
        self.overdueCount = overdueCount
    }
}

// MARK: - Agent Tool Payload (`[[TASK_LEDGER]]`)

public enum TaskLedgerToolAction: Equatable, Sendable {
    case create(
        title: String,
        details: String,
        priority: TaskLedgerPriority,
        dueAt: Date?,
        direction: TaskLedgerDirection = .ownerCommitment,
        counterparty: String? = nil
    )
    case updateStatus(id: String, status: TaskLedgerStatus, details: String?)
    case list(includeCompleted: Bool)
    case delete(id: String)

    public static func parse(from rawBlock: String, now: Date = Date()) -> Result<TaskLedgerToolAction, TaskLedgerStoreError> {
        var cleaned = rawBlock.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let nl = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: nl)...])
            }
            if cleaned.hasSuffix("```") {
                cleaned = String(cleaned.dropLast(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else {
            return .failure(.invalidPayload("Empty [[TASK_LEDGER]] payload."))
        }

        guard let data = cleaned.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Plain text shorthand creates an open task
            return .success(.create(title: cleaned, details: "", priority: .normal, dueAt: nil))
        }

        let action = ((json["action"] as? String) ?? (json["op"] as? String) ?? "list")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch action {
        case "create", "add", "new":
            let title = ((json["title"] as? String) ?? (json["task"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else {
                return .failure(.invalidPayload("Task creation requires a non-empty \"title\"."))
            }
            let details = ((json["details"] as? String) ?? (json["notes"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let priorityRaw = ((json["priority"] as? String) ?? "normal").lowercased()
            let priority = TaskLedgerPriority(rawValue: priorityRaw) ?? .normal
            var dueAt: Date?
            if let iso = json["due_at"] as? String {
                let parser = ISO8601DateFormatter()
                parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                dueAt = parser.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
            } else if let hours = json["due_in_hours"] as? Double, hours > 0 {
                dueAt = now.addingTimeInterval(hours * 3600)
            } else if let hoursInt = json["due_in_hours"] as? Int, hoursInt > 0 {
                dueAt = now.addingTimeInterval(Double(hoursInt) * 3600)
            }
            let directionRaw = ((json["direction"] as? String) ?? (json["kind"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let direction: TaskLedgerDirection = (directionRaw == "waiting_on_other" || directionRaw == "waiting_on" || directionRaw == "other" || (json["status"] as? String)?.lowercased() == "waiting")
                ? .waitingOnOther
                : .ownerCommitment
            let rawCounterparty = ((json["counterparty"] as? String) ?? (json["person"] as? String) ?? (json["waiting_on"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let counterparty = (rawCounterparty?.isEmpty == false) ? rawCounterparty : nil
            return .success(.create(
                title: title,
                details: details,
                priority: priority,
                dueAt: dueAt,
                direction: direction,
                counterparty: counterparty
            ))

        case "complete", "done":
            let id = ((json["id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else {
                return .failure(.invalidPayload("Completing a task requires \"id\"."))
            }
            let details = (json["details"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .success(.updateStatus(id: id, status: .done, details: details))

        case "cancel":
            let id = ((json["id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else {
                return .failure(.invalidPayload("Cancelling a task requires \"id\"."))
            }
            let details = (json["details"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .success(.updateStatus(id: id, status: .cancelled, details: details))

        case "update", "status", "set_status":
            let id = ((json["id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else {
                return .failure(.invalidPayload("Updating a task requires \"id\"."))
            }
            let statusRaw = ((json["status"] as? String) ?? "in_progress").lowercased()
            guard let status = TaskLedgerStatus(rawValue: statusRaw) else {
                return .failure(.invalidPayload("Unsupported status '\(statusRaw)'. Use open, in_progress, waiting, done, or cancelled."))
            }
            let details = (json["details"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .success(.updateStatus(id: id, status: status, details: details))

        case "delete", "remove":
            let id = ((json["id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else {
                return .failure(.invalidPayload("Deleting a task requires \"id\"."))
            }
            return .success(.delete(id: id))

        case "list":
            let includeCompleted = (json["include_completed"] as? Bool) ?? false
            return .success(.list(includeCompleted: includeCompleted))

        default:
            return .failure(.invalidPayload("Unsupported action '\(action)'. Use create, update, complete, cancel, list, or delete."))
        }
    }
}

// MARK: - Store Errors

public enum TaskLedgerStoreError: Error, LocalizedError, Equatable, Sendable {
    case openFailed(String)
    case executeFailed(String)
    case notFound(String)
    case invalidPayload(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Failed to open task ledger database: \(msg)"
        case .executeFailed(let msg): return "Task ledger SQLite error: \(msg)"
        case .notFound(let id): return "Task '\(id)' not found in ledger."
        case .invalidPayload(let msg): return msg
        }
    }
}

// MARK: - SQLite Task Ledger Store

/// Persistent SQLite Task Ledger storing active tasks, promises, and follow-up commitments.
/// Shares `~/Library/Application Support/OpenBot/state.db` with `SessionMemoryStore` in WAL mode.
public final class TaskLedgerStore: @unchecked Sendable {
    public let databaseURL: URL
    private let lock = NSLock()
    private var db: OpaquePointer?

    public init(databaseURL: URL? = nil) throws {
        if let databaseURL {
            self.databaseURL = databaseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.databaseURL = appSupport
                .appendingPathComponent("OpenBot", isDirectory: true)
                .appendingPathComponent("state.db")
        }

        let dir = self.databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(self.databaseURL.path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let errMsg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            if let handle { sqlite3_close(handle) }
            throw TaskLedgerStoreError.openFailed(errMsg)
        }
        self.db = opened
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.databaseURL.path)

        try initializeSchemaLocked()
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
        lock.unlock()
    }

    private func initializeSchemaLocked() throws {
        let schemaSQL = """
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        PRAGMA busy_timeout = 5000;

        CREATE TABLE IF NOT EXISTS task_ledger (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            details TEXT NOT NULL DEFAULT '',
            status TEXT NOT NULL DEFAULT 'open',
            priority TEXT NOT NULL DEFAULT 'normal',
            source TEXT NOT NULL DEFAULT 'chat',
            chat_id TEXT,
            loop_id TEXT,
            due_at REAL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            completed_at REAL,
            direction TEXT NOT NULL DEFAULT 'owner_commitment',
            counterparty TEXT
        );

        CREATE TABLE IF NOT EXISTS commitment_runs (
            task_id TEXT PRIMARY KEY, phase TEXT NOT NULL DEFAULT 'waiting',
            result TEXT, retry REAL NOT NULL DEFAULT 0
        );
        CREATE TRIGGER IF NOT EXISTS capture_commitment AFTER INSERT ON task_ledger
        WHEN NEW.id LIKE 'promise-%' BEGIN
            INSERT INTO commitment_runs(task_id) VALUES(NEW.id);
        END;
        CREATE TRIGGER IF NOT EXISTS close_commitment AFTER UPDATE OF status ON task_ledger
        WHEN NEW.status IN ('done','cancelled') BEGIN
            UPDATE commitment_runs SET phase=NEW.status, result=NULL WHERE task_id=NEW.id;
        END;
        CREATE TRIGGER IF NOT EXISTS revise_commitment AFTER UPDATE OF title,details,due_at ON task_ledger
        WHEN NEW.status IN ('open','in_progress','waiting') AND
            (NEW.title != OLD.title OR NEW.details != OLD.details OR NEW.due_at IS NOT OLD.due_at) BEGIN
            UPDATE commitment_runs SET phase='waiting', result=NULL, retry=0
            WHERE task_id=NEW.id AND phase IN ('ready','researching','failed','clarification');
        END;
        CREATE TRIGGER IF NOT EXISTS forget_commitment AFTER DELETE ON task_ledger BEGIN
            UPDATE commitment_runs SET phase='cancelled', result=NULL WHERE task_id=OLD.id;
        END;

        CREATE INDEX IF NOT EXISTS idx_task_ledger_status_due
            ON task_ledger(status, due_at, updated_at DESC);
        """
        try execSQL(schemaSQL)
        // Safe migration for pre-existing databases without direction/counterparty columns
        try? execSQL("ALTER TABLE task_ledger ADD COLUMN direction TEXT NOT NULL DEFAULT 'owner_commitment';")
        try? execSQL("ALTER TABLE task_ledger ADD COLUMN counterparty TEXT;")
    }

    // MARK: - CRUD

    @discardableResult
    public func createTask(
        eventID: String? = nil,
        title: String,
        details: String = "",
        priority: TaskLedgerPriority = .normal,
        status: TaskLedgerStatus = .open,
        direction: TaskLedgerDirection = .ownerCommitment,
        counterparty: String? = nil,
        source: String = "chat",
        chatID: String? = nil,
        loopID: String? = nil,
        dueAt: Date? = nil,
        now: Date = Date()
    ) throws -> TaskLedgerItem {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw TaskLedgerStoreError.invalidPayload("Task title cannot be empty.")
        }

        let effectiveStatus: TaskLedgerStatus = (direction == .waitingOnOther && status == .open) ? .waiting : status
        let cleanedCounterparty = counterparty?.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = TaskLedgerItem(
            id: eventID ?? "task-\(UUID().uuidString.prefix(8).lowercased())",
            title: trimmedTitle,
            details: details.trimmingCharacters(in: .whitespacesAndNewlines),
            status: effectiveStatus,
            priority: priority,
            direction: direction,
            counterparty: (cleanedCounterparty?.isEmpty == false) ? cleanedCounterparty : nil,
            source: source,
            chatID: chatID,
            loopID: loopID,
            dueAt: dueAt,
            createdAt: now,
            updatedAt: now,
            completedAt: effectiveStatus == .done ? now : nil
        )

        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw TaskLedgerStoreError.executeFailed("Database is closed.") }

        let sql = """
        INSERT INTO task_ledger
            (id, title, details, status, priority, source, chat_id, loop_id, due_at, created_at, updated_at, completed_at, direction, counterparty)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TaskLedgerStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, item.id, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, item.title, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 3, item.details, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 4, item.status.rawValue, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 5, item.priority.rawValue, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 6, item.source, -1, sqliteTransient)
        bindOptionalText(stmt, index: 7, value: item.chatID)
        bindOptionalText(stmt, index: 8, value: item.loopID)
        bindOptionalDouble(stmt, index: 9, value: item.dueAt?.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 10, item.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 11, item.updatedAt.timeIntervalSince1970)
        bindOptionalDouble(stmt, index: 12, value: item.completedAt?.timeIntervalSince1970)
        sqlite3_bind_text(stmt, 13, item.direction.rawValue, -1, sqliteTransient)
        bindOptionalText(stmt, index: 14, value: item.counterparty)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw TaskLedgerStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
        return item
    }

    public func task(id: String) -> TaskLedgerItem? {
        lock.lock()
        defer { lock.unlock() }
        return fetchTaskLocked(id: id)
    }

    /// Edit only fields exposed in the task editor. A concurrent agent update must not
    /// be replaced by an older draft, including a change made from another connection.
    @discardableResult
    public func editTask(_ original: TaskLedgerItem, title: String, details: String,
                         priority: TaskLedgerPriority, dueAt: Date?, now: Date = Date()) throws -> TaskLedgerItem {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw TaskLedgerStoreError.invalidPayload("Enter a task title.") }
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw TaskLedgerStoreError.executeFailed("Database is closed.") }
        let sql = """
        UPDATE task_ledger SET title = ?, details = ?, priority = ?, due_at = ?, updated_at = ?
        WHERE id = ? AND updated_at = ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TaskLedgerStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, name, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, details.trimmingCharacters(in: .whitespacesAndNewlines), -1, sqliteTransient)
        sqlite3_bind_text(stmt, 3, priority.rawValue, -1, sqliteTransient)
        bindOptionalDouble(stmt, index: 4, value: dueAt?.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 5, now.timeIntervalSince1970)
        sqlite3_bind_text(stmt, 6, original.id, -1, sqliteTransient)
        sqlite3_bind_double(stmt, 7, original.updatedAt.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw TaskLedgerStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
        guard sqlite3_changes(db) == 1, let saved = fetchTaskLocked(id: original.id) else {
            throw TaskLedgerStoreError.invalidPayload("This task changed or was removed. Copy your edits and reopen it.")
        }
        return saved
    }

    @discardableResult
    public func updateStatus(
        id: String,
        status: TaskLedgerStatus,
        appendedDetails: String? = nil,
        now: Date = Date()
    ) throws -> TaskLedgerItem {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw TaskLedgerStoreError.executeFailed("Database is closed.") }
        guard var existing = fetchTaskLocked(id: id) else {
            throw TaskLedgerStoreError.notFound(id)
        }

        existing.status = status
        existing.updatedAt = now
        if status == .done {
            existing.completedAt = now
        } else if status.isActive {
            existing.completedAt = nil
        }
        if let appended = appendedDetails?.trimmingCharacters(in: .whitespacesAndNewlines), !appended.isEmpty {
            existing.details = existing.details.isEmpty ? appended : "\(existing.details)\n\(appended)"
        }

        let sql = """
        UPDATE task_ledger
        SET status = ?, details = ?, updated_at = ?, completed_at = ?
        WHERE id = ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TaskLedgerStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, existing.status.rawValue, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, existing.details, -1, sqliteTransient)
        sqlite3_bind_double(stmt, 3, existing.updatedAt.timeIntervalSince1970)
        bindOptionalDouble(stmt, index: 4, value: existing.completedAt?.timeIntervalSince1970)
        sqlite3_bind_text(stmt, 5, existing.id, -1, sqliteTransient)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw TaskLedgerStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
        return existing
    }

    public func deleteTask(id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw TaskLedgerStoreError.executeFailed("Database is closed.") }

        let sql = "DELETE FROM task_ledger WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TaskLedgerStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw TaskLedgerStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
        if sqlite3_changes(db) == 0 {
            throw TaskLedgerStoreError.notFound(id)
        }
    }

    public func listTasks(includeCompleted: Bool = false, limit: Int = 100) -> [TaskLedgerItem] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }

        let sql: String
        if includeCompleted {
            sql = """
            SELECT id, title, details, status, priority, source, chat_id, loop_id, due_at, created_at, updated_at, completed_at, direction, counterparty
            FROM task_ledger
            ORDER BY updated_at DESC
            LIMIT ?;
            """
        } else {
            sql = """
            SELECT id, title, details, status, priority, source, chat_id, loop_id, due_at, created_at, updated_at, completed_at, direction, counterparty
            FROM task_ledger
            WHERE status IN ('open', 'in_progress', 'waiting')
            ORDER BY updated_at DESC
            LIMIT ?;
            """
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(max(1, limit)))

        var items: [TaskLedgerItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            items.append(readRow(stmt))
        }

        // Sort active tasks by priority, then due date, then newest update
        return items.sorted { lhs, rhs in
            if lhs.status.isActive != rhs.status.isActive {
                return lhs.status.isActive
            }
            if lhs.priority.sortRank != rhs.priority.sortRank {
                return lhs.priority.sortRank < rhs.priority.sortRank
            }
            switch (lhs.dueAt, rhs.dueAt) {
            case let (l?, r?) where l != r:
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return lhs.updatedAt > rhs.updatedAt
            }
        }
    }

    public func stats() -> TaskLedgerStats {
        let all = listTasks(includeCompleted: true, limit: 500)
        var openCount = 0
        var inProgressCount = 0
        var waitingCount = 0
        var doneCount = 0
        var cancelledCount = 0
        var overdueCount = 0

        for item in all {
            switch item.status {
            case .open: openCount += 1
            case .inProgress: inProgressCount += 1
            case .waiting: waitingCount += 1
            case .done: doneCount += 1
            case .cancelled: cancelledCount += 1
            }
            if item.isOverdue {
                overdueCount += 1
            }
        }

        return TaskLedgerStats(
            openCount: openCount,
            inProgressCount: inProgressCount,
            waitingCount: waitingCount,
            doneCount: doneCount,
            cancelledCount: cancelledCount,
            overdueCount: overdueCount
        )
    }

    // MARK: - Formatting

    public func formatLedgerList(includeCompleted: Bool = false, limit: Int = 25) -> String {
        let items = listTasks(includeCompleted: includeCompleted, limit: limit)
        guard !items.isEmpty else {
            return includeCompleted
                ? "Task Ledger is empty."
                : "No active tasks or promises in Task Ledger."
        }

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"

        let lines = items.map { item -> String in
            let badge: String
            switch item.status {
            case .open: badge = "○"
            case .inProgress: badge = "◐"
            case .waiting: badge = "◷"
            case .done: badge = "✓"
            case .cancelled: badge = "✕"
            }
            let dirTag = item.direction == .waitingOnOther
                ? " [WAITING ON\(item.counterparty.map { ": \($0)" } ?? "")]"
                : (item.counterparty.map { " [for \($0)]" } ?? "")
            let dueStr = item.dueAt.map { " · due \(df.string(from: $0))\(item.isOverdue ? " [OVERDUE]" : "")" } ?? ""
            let detailStr = item.details.isEmpty ? "" : " — \(item.details.prefix(120))"
            return "\(badge) `\(item.id)` [\(item.priority.rawValue)]\(dirTag) **\(item.title)** (\(item.status.displayName)\(dueStr))\(detailStr)"
        }
        return lines.joined(separator: "\n")
    }

    /// Compact summary injected into the dynamic system prompt suffix.
    public func formatPromptSummary(limit: Int = 10) -> String {
        Self.formatPromptSummary(for: listTasks(includeCompleted: false, limit: limit))
    }

    public static func formatPromptSummary(for tasks: [TaskLedgerItem]) -> String {
        guard !tasks.isEmpty else { return "" }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        let lines = tasks.map { item -> String in
            let dir = item.direction == .waitingOnOther ? "waiting_on_other" : "my_promise"
            let who = item.counterparty.map { ", counterparty=\($0)" } ?? ""
            let due = item.dueAt.map { ", due \(df.string(from: $0))" } ?? ""
            return "- [\(item.id)] (\(dir)\(who), \(item.status.rawValue), \(item.priority.rawValue)\(due)) \(item.title)"
        }
        return "ACTIVE TASK LEDGER (\(tasks.count) open commitment(s)):\n" + lines.joined(separator: "\n")
    }

    // MARK: - SQLite Helpers

    private func fetchTaskLocked(id: String) -> TaskLedgerItem? {
        guard let db else { return nil }
        let sql = """
        SELECT id, title, details, status, priority, source, chat_id, loop_id, due_at, created_at, updated_at, completed_at, direction, counterparty
        FROM task_ledger
        WHERE id = ?
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readRow(stmt)
    }

    private func readRow(_ stmt: OpaquePointer) -> TaskLedgerItem {
        let id = columnText(stmt, 0) ?? ""
        let title = columnText(stmt, 1) ?? ""
        let details = columnText(stmt, 2) ?? ""
        let status = TaskLedgerStatus(rawValue: columnText(stmt, 3) ?? "open") ?? .open
        let priority = TaskLedgerPriority(rawValue: columnText(stmt, 4) ?? "normal") ?? .normal
        let source = columnText(stmt, 5) ?? "chat"
        let chatID = columnText(stmt, 6)
        let loopID = columnText(stmt, 7)
        let dueAt = columnOptionalDouble(stmt, 8).map { Date(timeIntervalSince1970: $0) }
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
        let completedAt = columnOptionalDouble(stmt, 11).map { Date(timeIntervalSince1970: $0) }
        let direction = TaskLedgerDirection(rawValue: columnText(stmt, 12) ?? "owner_commitment") ?? .ownerCommitment
        let counterparty = columnText(stmt, 13)

        return TaskLedgerItem(
            id: id,
            title: title,
            details: details,
            status: status,
            priority: priority,
            direction: direction,
            counterparty: counterparty,
            source: source,
            chatID: chatID,
            loopID: loopID,
            dueAt: dueAt,
            createdAt: createdAt,
            updatedAt: updatedAt,
            completedAt: completedAt
        )
    }

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: ptr)
    }

    private func columnOptionalDouble(_ stmt: OpaquePointer, _ index: Int32) -> Double? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return sqlite3_column_double(stmt, index)
    }

    private func bindOptionalText(_ stmt: OpaquePointer, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalDouble(_ stmt: OpaquePointer, index: Int32, value: Double?) {
        if let value {
            sqlite3_bind_double(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func execSQL(_ sql: String) throws {
        guard let db else { throw TaskLedgerStoreError.executeFailed("Database is closed.") }
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errPtr)
        if rc != SQLITE_OK {
            let msg = errPtr.map { String(cString: $0) } ?? "SQLite error \(rc)"
            if let errPtr { sqlite3_free(errPtr) }
            throw TaskLedgerStoreError.executeFailed(msg)
        }
    }
}

public struct CommitmentRun: Sendable {
    public let task: TaskLedgerItem
    public let phase: String
    public let result: String?
}

extension TaskLedgerStore {
    /// A lease can only replay public reads. Delivery uses the task ID as a local message ID.
    public func pendingCommitments(now: Date, prepareAhead: TimeInterval = 0) throws -> [CommitmentRun] {
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        SELECT task_id, phase, result FROM commitment_runs JOIN task_ledger ON id=task_id
        WHERE status IN ('open','in_progress','waiting') AND due_at <= ? AND retry <= ?
        AND phase IN ('waiting','researching','ready','failed') ORDER BY due_at, task_id
        """
        var stmt: OpaquePointer?
        guard let db, sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TaskLedgerStoreError.executeFailed("Cannot load commitments.")
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970 + max(0, prepareAhead))
        sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
        var runs = [CommitmentRun]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let id = columnText(stmt, 0), let task = fetchTaskLocked(id: id) {
                runs.append(.init(task: task, phase: columnText(stmt, 1) ?? "", result: columnText(stmt, 2)))
            }
        }
        return runs
    }

    public func checkpoint(_ task: TaskLedgerItem, phase: String, result: String? = nil,
                           retry: Date = .distantPast) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let db, task.status.isActive, fetchTaskLocked(id: task.id) == task else { throw CancellationError() }
        let sql = """
        UPDATE commitment_runs SET phase=?, result=?, retry=? WHERE task_id=?
        AND phase IN ('waiting','researching','ready','failed')
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TaskLedgerStoreError.executeFailed("Cannot save commitment.")
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, phase, -1, sqliteTransient)
        bindOptionalText(stmt, index: 2, value: result)
        sqlite3_bind_double(stmt, 3, retry.timeIntervalSince1970)
        sqlite3_bind_text(stmt, 4, task.id, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw CancellationError() }
    }

    public func sawCommitment(_ id: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        guard let db, sqlite3_prepare_v2(db, "SELECT 1 FROM commitment_runs WHERE task_id=?", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { throw TaskLedgerStoreError.executeFailed("Cannot check event.") }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
        return sqlite3_step(stmt) == SQLITE_ROW
    }
}
