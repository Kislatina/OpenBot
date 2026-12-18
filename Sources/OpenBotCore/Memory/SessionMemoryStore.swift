import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

// MARK: - Models

public struct PersistedSessionMessage: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let sessionID: String
    public let chatID: String
    public let role: String
    public let content: String
    public let source: String
    public let isArchived: Bool
    public let createdAt: Date

    public init(
        id: Int64,
        sessionID: String,
        chatID: String,
        role: String,
        content: String,
        source: String,
        isArchived: Bool,
        createdAt: Date
    ) {
        self.id = id
        self.sessionID = sessionID
        self.chatID = chatID
        self.role = role
        self.content = content
        self.source = source
        self.isArchived = isArchived
        self.createdAt = createdAt
    }

    public var asChatMessage: ChatMessage {
        ChatMessage(role: role, content: content)
    }
}

public struct SessionSearchHit: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let message: PersistedSessionMessage
    public let snippet: String
    public let rank: Double
    public let surroundingContext: [PersistedSessionMessage]

    public init(
        id: Int64,
        message: PersistedSessionMessage,
        snippet: String,
        rank: Double,
        surroundingContext: [PersistedSessionMessage] = []
    ) {
        self.id = id
        self.message = message
        self.snippet = snippet
        self.rank = rank
        self.surroundingContext = surroundingContext
    }
}

public struct ProactiveRunRecord: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let loopID: String
    public let loopName: String
    public let triggerType: String
    public let status: String
    public let preCheckOutput: String?
    public let resultPreview: String?
    public let error: String?
    public let startedAt: Date
    public let finishedAt: Date

    public init(
        id: Int64,
        loopID: String,
        loopName: String,
        triggerType: String,
        status: String,
        preCheckOutput: String? = nil,
        resultPreview: String? = nil,
        error: String? = nil,
        startedAt: Date,
        finishedAt: Date
    ) {
        self.id = id
        self.loopID = loopID
        self.loopName = loopName
        self.triggerType = triggerType
        self.status = status
        self.preCheckOutput = preCheckOutput
        self.resultPreview = resultPreview
        self.error = error
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

public struct SessionMemoryStats: Equatable, Sendable {
    public let totalMessages: Int
    public let activeMessages: Int
    public let distinctChats: Int
    public let totalProactiveRuns: Int
    public let databaseSizeBytes: Int64

    public init(
        totalMessages: Int,
        activeMessages: Int,
        distinctChats: Int,
        totalProactiveRuns: Int,
        databaseSizeBytes: Int64
    ) {
        self.totalMessages = totalMessages
        self.activeMessages = activeMessages
        self.distinctChats = distinctChats
        self.totalProactiveRuns = totalProactiveRuns
        self.databaseSizeBytes = databaseSizeBytes
    }
}

// MARK: - Agent Tool Payload Parsing (`[[SESSION_SEARCH]]`)

public struct SessionSearchQuery: Equatable, Sendable {
    public let query: String
    public let chatID: String?
    public let source: String?
    public let windowHours: Double?
    public let limit: Int
    public let contextWindow: Int

    public init(
        query: String,
        chatID: String? = nil,
        source: String? = nil,
        windowHours: Double? = nil,
        limit: Int = 8,
        contextWindow: Int = 1
    ) {
        self.query = query
        self.chatID = chatID
        self.source = source
        self.windowHours = windowHours
        self.limit = min(max(limit, 1), 25)
        self.contextWindow = min(max(contextWindow, 0), 5)
    }

    public static func parse(from rawBlock: String) -> SessionSearchQuery? {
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
        guard !cleaned.isEmpty else { return nil }

        if let data = cleaned.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let q = ((json["query"] as? String) ?? (json["q"] as? String) ?? (json["keywords"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return nil }
            let chatID = (json["chat_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let source = (json["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let limit = (json["limit"] as? Int) ?? (json["max_results"] as? Int) ?? 8
            let contextWindow = (json["context_window"] as? Int) ?? (json["context"] as? Int) ?? 1

            let windowHours: Double?
            if let hrs = json["window_hours"] as? Double {
                windowHours = hrs > 0 ? hrs : nil
            } else if let hrsInt = json["window_hours"] as? Int {
                windowHours = hrsInt > 0 ? Double(hrsInt) : nil
            } else if let windowStr = (json["window"] as? String) ?? (json["since"] as? String) {
                windowHours = parseWindowString(windowStr)
            } else {
                windowHours = nil
            }

            return SessionSearchQuery(
                query: q,
                chatID: chatID?.isEmpty == false ? chatID : nil,
                source: source?.isEmpty == false ? source : nil,
                windowHours: windowHours,
                limit: limit,
                contextWindow: contextWindow
            )
        }

        // Plain text shorthand: e.g. `[[SESSION_SEARCH]] deployment rollback`
        return SessionSearchQuery(query: cleaned)
    }

    public static func parseWindowString(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }
        if s.hasSuffix("d"), let val = Double(s.dropLast()), val > 0 {
            return val * 24.0
        }
        if s.hasSuffix("h"), let val = Double(s.dropLast()), val > 0 {
            return val
        }
        if s.hasSuffix("w"), let val = Double(s.dropLast()), val > 0 {
            return val * 24.0 * 7.0
        }
        if s.hasSuffix("m"), let val = Double(s.dropLast()), val > 0 {
            return val / 60.0
        }
        if let val = Double(s), val > 0 {
            return val
        }
        return nil
    }
}

/// Payload for `[[SESSION_RECENT]]`: deterministic chronological listing of recorded
/// conversations across ALL chats since a window start (no keyword matching required).
/// Used by the twice-daily Daily Analysis audit so completeness does not depend on the
/// LLM guessing search keywords for FTS5.
public struct SessionRecentQuery: Equatable, Sendable {
    public let windowHours: Double
    public let limit: Int
    public let source: String?
    public let chatID: String?

    public init(
        windowHours: Double = 24,
        limit: Int = 100,
        source: String? = nil,
        chatID: String? = nil
    ) {
        self.windowHours = windowHours > 0 ? windowHours : 24
        self.limit = min(max(limit, 1), 500)
        self.source = source?.isEmpty == false ? source : nil
        self.chatID = chatID?.isEmpty == false ? chatID : nil
    }

    public func resolvedSince(now: Date = Date()) -> Date {
        now.addingTimeInterval(-windowHours * 3600.0)
    }

    public static func parse(from rawBlock: String) -> SessionRecentQuery {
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
        guard !cleaned.isEmpty else { return SessionRecentQuery() }

        if let data = cleaned.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let limit = (json["limit"] as? Int) ?? (json["max_results"] as? Int) ?? 100
            let source = (json["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let chatID = ((json["chat_id"] as? String) ?? (json["chatID"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let windowHours: Double
            if let hrs = json["window_hours"] as? Double, hrs > 0 {
                windowHours = hrs
            } else if let hrsInt = json["window_hours"] as? Int, hrsInt > 0 {
                windowHours = Double(hrsInt)
            } else if let windowStr = (json["window"] as? String) ?? (json["since"] as? String),
                      let parsed = SessionSearchQuery.parseWindowString(windowStr) {
                windowHours = parsed
            } else {
                windowHours = 24
            }

            return SessionRecentQuery(
                windowHours: windowHours,
                limit: limit,
                source: source,
                chatID: chatID
            )
        }

        // Plain-text shorthand: a bare window such as `12h`, `7d`, or `24`.
        if let parsed = SessionSearchQuery.parseWindowString(cleaned) {
            return SessionRecentQuery(windowHours: parsed)
        }
        return SessionRecentQuery()
    }
}

// MARK: - SQLite FTS5 Session Memory Store

public enum SessionMemoryStoreError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case executeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Failed to open session memory database: \(msg)"
        case .executeFailed(let msg): return "SQLite execution error: \(msg)"
        }
    }
}

/// Persistent cross-session conversation and proactive run store backed by SQLite3 + FTS5.
/// Stored by default at `~/Library/Application Support/OpenBot/state.db`.
public final class SessionMemoryStore: @unchecked Sendable {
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
            throw SessionMemoryStoreError.openFailed(errMsg)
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

    // MARK: - Schema

    private func initializeSchemaLocked() throws {
        let schemaSQL = """
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        PRAGMA busy_timeout = 5000;

        CREATE TABLE IF NOT EXISTS messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id TEXT NOT NULL,
            chat_id TEXT NOT NULL,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            source TEXT NOT NULL DEFAULT 'telegram',
            is_archived INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_messages_chat_active
            ON messages(chat_id, is_archived, created_at);
        CREATE INDEX IF NOT EXISTS idx_messages_created_at
            ON messages(created_at);
        CREATE INDEX IF NOT EXISTS idx_messages_source
            ON messages(source, created_at);

        CREATE VIRTUAL TABLE IF NOT EXISTS messages_fts USING fts5(
            content,
            content='messages',
            content_rowid='id',
            tokenize='unicode61 remove_diacritics 2'
        );

        CREATE TRIGGER IF NOT EXISTS messages_ai AFTER INSERT ON messages BEGIN
            INSERT INTO messages_fts(rowid, content) VALUES (new.id, new.content);
        END;

        CREATE TRIGGER IF NOT EXISTS messages_ad AFTER DELETE ON messages BEGIN
            INSERT INTO messages_fts(messages_fts, rowid, content) VALUES('delete', old.id, old.content);
        END;

        CREATE TRIGGER IF NOT EXISTS messages_au AFTER UPDATE ON messages BEGIN
            INSERT INTO messages_fts(messages_fts, rowid, content) VALUES('delete', old.id, old.content);
            INSERT INTO messages_fts(rowid, content) VALUES (new.id, new.content);
        END;

        CREATE TABLE IF NOT EXISTS proactive_runs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            loop_id TEXT NOT NULL,
            loop_name TEXT NOT NULL,
            trigger_type TEXT NOT NULL,
            status TEXT NOT NULL,
            precheck_output TEXT,
            result_preview TEXT,
            error TEXT,
            started_at REAL NOT NULL,
            finished_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_proactive_runs_loop
            ON proactive_runs(loop_id, started_at DESC);
        """

        try execSQL(schemaSQL)
        try execSQL(WorkSnapshot.schema)
    }

    func withWorkDatabase<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw SessionMemoryStoreError.executeFailed("Database closed.") }
        try execSQL("BEGIN IMMEDIATE")
        do {
            let value = try body(db)
            try execSQL("COMMIT")
            return value
        } catch {
            try? execSQL("ROLLBACK")
            throw error
        }
    }

    // MARK: - Message Persistence

    @discardableResult
    public func recordMessage(
        chatID: String,
        role: String,
        content: String,
        source: String = "telegram",
        sessionID: String? = nil,
        createdAt: Date = Date()
    ) -> Int64? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        lock.lock()
        defer { lock.unlock() }
        guard let db else { return nil }

        let resolvedSession = sessionID ?? "chat:\(chatID)"
        let sql = """
        INSERT INTO messages (session_id, chat_id, role, content, source, is_archived, created_at)
        VALUES (?, ?, ?, ?, ?, 0, ?);
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, resolvedSession, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, chatID, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 3, role, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 4, trimmed, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 5, source, -1, sqliteTransient)
        sqlite3_bind_double(stmt, 6, createdAt.timeIntervalSince1970)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            return nil
        }
        return sqlite3_last_insert_rowid(db)
    }

    /// Loads the most recent active (non-archived) messages for a chat in chronological order.
    public func recentMessages(chatID: String, limit: Int = 24) -> [PersistedSessionMessage] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }

        let sql = """
        SELECT id, session_id, chat_id, role, content, source, is_archived, created_at
        FROM (
            SELECT id, session_id, chat_id, role, content, source, is_archived, created_at
            FROM messages
            WHERE chat_id = ? AND is_archived = 0
            ORDER BY id DESC
            LIMIT ?
        )
        ORDER BY id ASC;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, chatID, -1, sqliteTransient)
        sqlite3_bind_int(stmt, 2, Int32(max(1, limit)))

        var results: [PersistedSessionMessage] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(readMessageRow(stmt))
        }
        return results
    }

    /// Lists recorded messages across ALL chats created at or after `since`, in chronological
    /// order. Unlike FTS5 `search`, this is deterministic and needs no keywords — the basis for
    /// complete "what was discussed since the last sweep" audits. Archived messages are included
    /// so cleared chats are still auditable. When `excludingLoopTriggers` is true, proactive loop
    /// trigger user messages (`[PROACTIVE LOOP TRIGGERED ...]`) are omitted.
    public func messagesAcrossChats(
        since: Date,
        source: String? = nil,
        chatID: String? = nil,
        limit: Int = 100,
        excludingLoopTriggers: Bool = false
    ) -> [PersistedSessionMessage] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }

        var whereClauses = ["created_at >= ?"]
        if source?.isEmpty == false { whereClauses.append("source = ?") }
        if chatID?.isEmpty == false { whereClauses.append("chat_id = ?") }
        if excludingLoopTriggers { whereClauses.append("content NOT LIKE ?") }

        let sql = """
        SELECT id, session_id, chat_id, role, content, source, is_archived, created_at
        FROM (
            SELECT id, session_id, chat_id, role, content, source, is_archived, created_at
            FROM messages
            WHERE \(whereClauses.joined(separator: " AND "))
            ORDER BY id DESC
            LIMIT ?
        )
        ORDER BY id ASC;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var bindIndex: Int32 = 1
        sqlite3_bind_double(stmt, bindIndex, since.timeIntervalSince1970); bindIndex += 1
        if let source, !source.isEmpty {
            sqlite3_bind_text(stmt, bindIndex, source, -1, sqliteTransient); bindIndex += 1
        }
        if let chatID, !chatID.isEmpty {
            sqlite3_bind_text(stmt, bindIndex, chatID, -1, sqliteTransient); bindIndex += 1
        }
        if excludingLoopTriggers {
            sqlite3_bind_text(stmt, bindIndex, "[PROACTIVE LOOP TRIGGERED%", -1, sqliteTransient); bindIndex += 1
        }
        sqlite3_bind_int(stmt, bindIndex, Int32(min(max(limit, 1), 500)))

        var results: [PersistedSessionMessage] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            results.append(readMessageRow(stmt))
        }
        return results
    }

    /// Archives active messages for a chat (used by `/clear` and `/new`) so the live context resets
    /// while historical messages remain searchable via `session_search`.
    public func archiveActiveMessages(chatID: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }

        let sql = "UPDATE messages SET is_archived = 1 WHERE chat_id = ? AND is_archived = 0;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, chatID, -1, sqliteTransient)
        _ = sqlite3_step(stmt)
    }

    // MARK: - FTS5 Cross-Session Search (`session_search`)

    /// Searches past messages across all sessions using SQLite FTS5 BM25 ranking.
    /// Supports optional `chatID`, `source`, and `windowHours` filters, and loads `contextWindow`
    /// neighboring messages around each hit.
    public func search(
        query rawQuery: String,
        chatID: String? = nil,
        source: String? = nil,
        windowHours: Double? = nil,
        limit: Int = 8,
        contextWindow: Int = 1,
        now: Date = Date()
    ) -> [SessionSearchHit] {
        let tokens = Self.extractSearchTokens(from: rawQuery)
        guard !tokens.isEmpty else { return [] }

        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }

        let clampedLimit = min(max(limit, 1), 50)
        let clampedContext = min(max(contextWindow, 0), 5)
        let minTimestamp: Double? = windowHours.map { now.timeIntervalSince1970 - ($0 * 3600.0) }

        // First try strict AND prefix match (all tokens present); if empty and multiple tokens, fall back to OR.
        let strictFTS = tokens.map { "\"\($0)\"*" }.joined(separator: " ")
        var hits = executeFTSSearchLocked(
            db: db,
            ftsQuery: strictFTS,
            chatID: chatID,
            source: source,
            minTimestamp: minTimestamp,
            limit: clampedLimit,
            contextWindow: clampedContext
        )

        if hits.isEmpty && tokens.count > 1 {
            let relaxedFTS = tokens.map { "\"\($0)\"*" }.joined(separator: " OR ")
            hits = executeFTSSearchLocked(
                db: db,
                ftsQuery: relaxedFTS,
                chatID: chatID,
                source: source,
                minTimestamp: minTimestamp,
                limit: clampedLimit,
                contextWindow: clampedContext
            )
        }

        return hits
    }

    public func search(_ query: SessionSearchQuery, now: Date = Date()) -> [SessionSearchHit] {
        search(
            query: query.query,
            chatID: query.chatID,
            source: query.source,
            windowHours: query.windowHours,
            limit: query.limit,
            contextWindow: query.contextWindow,
            now: now
        )
    }

    private func executeFTSSearchLocked(
        db: OpaquePointer,
        ftsQuery: String,
        chatID: String?,
        source: String?,
        minTimestamp: Double?,
        limit: Int,
        contextWindow: Int
    ) -> [SessionSearchHit] {
        var clauses: [String] = ["messages_fts MATCH ?"]
        if chatID != nil { clauses.append("m.chat_id = ?") }
        if source != nil { clauses.append("m.source = ?") }
        if minTimestamp != nil { clauses.append("m.created_at >= ?") }

        let sql = """
        SELECT
            m.id, m.session_id, m.chat_id, m.role, m.content, m.source, m.is_archived, m.created_at,
            snippet(messages_fts, 0, '[', ']', '...', 24) AS snip,
            bm25(messages_fts) AS rank
        FROM messages_fts
        JOIN messages m ON m.id = messages_fts.rowid
        WHERE \(clauses.joined(separator: " AND "))
        ORDER BY rank ASC, m.created_at DESC
        LIMIT ?;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var bindIdx: Int32 = 1
        sqlite3_bind_text(stmt, bindIdx, ftsQuery, -1, sqliteTransient); bindIdx += 1
        if let chatID {
            sqlite3_bind_text(stmt, bindIdx, chatID, -1, sqliteTransient); bindIdx += 1
        }
        if let source {
            sqlite3_bind_text(stmt, bindIdx, source, -1, sqliteTransient); bindIdx += 1
        }
        if let minTimestamp {
            sqlite3_bind_double(stmt, bindIdx, minTimestamp); bindIdx += 1
        }
        sqlite3_bind_int(stmt, bindIdx, Int32(limit))

        var rawHits: [(PersistedSessionMessage, String, Double)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let msg = readMessageRow(stmt)
            let snip = sqlite3_column_text(stmt, 8).map { String(cString: $0) } ?? String(msg.content.prefix(160))
            let rank = sqlite3_column_double(stmt, 9)
            rawHits.append((msg, snip, rank))
        }

        return rawHits.map { msg, snip, rank in
            let context = contextWindow > 0
                ? fetchSurroundingContextLocked(db: db, message: msg, window: contextWindow)
                : []
            return SessionSearchHit(
                id: msg.id,
                message: msg,
                snippet: snip,
                rank: rank,
                surroundingContext: context
            )
        }
    }

    private func fetchSurroundingContextLocked(
        db: OpaquePointer,
        message: PersistedSessionMessage,
        window: Int
    ) -> [PersistedSessionMessage] {
        let beforeSQL = """
        SELECT id, session_id, chat_id, role, content, source, is_archived, created_at
        FROM messages
        WHERE chat_id = ? AND id < ?
        ORDER BY id DESC
        LIMIT ?;
        """
        let afterSQL = """
        SELECT id, session_id, chat_id, role, content, source, is_archived, created_at
        FROM messages
        WHERE chat_id = ? AND id > ?
        ORDER BY id ASC
        LIMIT ?;
        """

        var before: [PersistedSessionMessage] = []
        var stmtBefore: OpaquePointer?
        if sqlite3_prepare_v2(db, beforeSQL, -1, &stmtBefore, nil) == SQLITE_OK, let stmt = stmtBefore {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, message.chatID, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 2, message.id)
            sqlite3_bind_int(stmt, 3, Int32(window))
            while sqlite3_step(stmt) == SQLITE_ROW {
                before.append(readMessageRow(stmt))
            }
        }

        var after: [PersistedSessionMessage] = []
        var stmtAfter: OpaquePointer?
        if sqlite3_prepare_v2(db, afterSQL, -1, &stmtAfter, nil) == SQLITE_OK, let stmt = stmtAfter {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, message.chatID, -1, sqliteTransient)
            sqlite3_bind_int64(stmt, 2, message.id)
            sqlite3_bind_int(stmt, 3, Int32(window))
            while sqlite3_step(stmt) == SQLITE_ROW {
                after.append(readMessageRow(stmt))
            }
        }

        return before.reversed() + after
    }

    // MARK: - Proactive Runs History

    @discardableResult
    public func recordProactiveRun(
        loopID: String,
        loopName: String,
        triggerType: String,
        status: String,
        preCheckOutput: String? = nil,
        resultPreview: String? = nil,
        error: String? = nil,
        startedAt: Date,
        finishedAt: Date = Date()
    ) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return nil }

        let sql = """
        INSERT INTO proactive_runs
            (loop_id, loop_name, trigger_type, status, precheck_output, result_preview, error, started_at, finished_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, loopID, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, loopName, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 3, triggerType, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 4, status, -1, sqliteTransient)
        bindOptionalText(stmt, index: 5, value: preCheckOutput)
        bindOptionalText(stmt, index: 6, value: resultPreview)
        bindOptionalText(stmt, index: 7, value: error)
        sqlite3_bind_double(stmt, 8, startedAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 9, finishedAt.timeIntervalSince1970)

        guard sqlite3_step(stmt) == SQLITE_DONE else { return nil }
        return sqlite3_last_insert_rowid(db)
    }

    public func recentProactiveRuns(loopID: String? = nil, limit: Int = 20) -> [ProactiveRunRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return [] }

        let sql: String
        if loopID != nil {
            sql = """
            SELECT id, loop_id, loop_name, trigger_type, status, precheck_output, result_preview, error, started_at, finished_at
            FROM proactive_runs
            WHERE loop_id = ?
            ORDER BY started_at DESC
            LIMIT ?;
            """
        } else {
            sql = """
            SELECT id, loop_id, loop_name, trigger_type, status, precheck_output, result_preview, error, started_at, finished_at
            FROM proactive_runs
            ORDER BY started_at DESC
            LIMIT ?;
            """
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }

        if let loopID {
            sqlite3_bind_text(stmt, 1, loopID, -1, sqliteTransient)
            sqlite3_bind_int(stmt, 2, Int32(max(1, limit)))
        } else {
            sqlite3_bind_int(stmt, 1, Int32(max(1, limit)))
        }

        var records: [ProactiveRunRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            records.append(ProactiveRunRecord(
                id: sqlite3_column_int64(stmt, 0),
                loopID: columnString(stmt, 1),
                loopName: columnString(stmt, 2),
                triggerType: columnString(stmt, 3),
                status: columnString(stmt, 4),
                preCheckOutput: columnOptionalString(stmt, 5),
                resultPreview: columnOptionalString(stmt, 6),
                error: columnOptionalString(stmt, 7),
                startedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8)),
                finishedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))
            ))
        }
        return records
    }

    // MARK: - Stats & Formatting

    public func stats() -> SessionMemoryStats {
        lock.lock()
        defer { lock.unlock() }
        guard let db else {
            return SessionMemoryStats(totalMessages: 0, activeMessages: 0, distinctChats: 0, totalProactiveRuns: 0, databaseSizeBytes: 0)
        }

        let total = querySingleInt(db, "SELECT COUNT(*) FROM messages;")
        let active = querySingleInt(db, "SELECT COUNT(*) FROM messages WHERE is_archived = 0;")
        let chats = querySingleInt(db, "SELECT COUNT(DISTINCT chat_id) FROM messages;")
        let runs = querySingleInt(db, "SELECT COUNT(*) FROM proactive_runs;")
        let attrs = try? FileManager.default.attributesOfItem(atPath: databaseURL.path)
        let sizeBytes = (attrs?[.size] as? Int64) ?? 0

        return SessionMemoryStats(
            totalMessages: total,
            activeMessages: active,
            distinctChats: chats,
            totalProactiveRuns: runs,
            databaseSizeBytes: sizeBytes
        )
    }

    public static func formatSearchResults(_ hits: [SessionSearchHit], query: String) -> String {
        guard !hits.isEmpty else {
            return "No past session messages matched '\(query)'."
        }

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"

        var lines: [String] = ["Found \(hits.count) session match(es) for \"\(query)\":"]
        for (idx, hit) in hits.enumerated() {
            let ts = df.string(from: hit.message.createdAt)
            let roleLabel = hit.message.role.uppercased()
            lines.append("")
            lines.append("\(idx + 1). [\(ts)] (\(hit.message.source) · chat \(hit.message.chatID) · \(roleLabel))")
            lines.append("   Match: \(hit.snippet)")
            if !hit.surroundingContext.isEmpty {
                for ctx in hit.surroundingContext {
                    let preview = String(ctx.content.replacingOccurrences(of: "\n", with: " ").prefix(160))
                    lines.append("   Context (\(ctx.role)): \(preview)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Formats a chronological cross-chat listing for `[[SESSION_RECENT]]` results and for
    /// injection into Daily Analysis sweep prompts. Content is preview-truncated per message.
    public static func formatRecentMessages(_ messages: [PersistedSessionMessage], since: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        let header = "Recorded conversations since \(df.string(from: since)) (\(messages.count) message(s), chronological):"
        guard !messages.isEmpty else {
            return header + "\n(No messages recorded in this window.)"
        }
        var lines: [String] = [header]
        for message in messages {
            let ts = df.string(from: message.createdAt)
            let preview = String(message.content.replacingOccurrences(of: "\n", with: " ").prefix(600))
            lines.append("[\(ts)] (\(message.source) · chat \(message.chatID) · \(message.role.uppercased())) \(preview)")
        }
        return lines.joined(separator: "\n")
    }

    public static func extractSearchTokens(from rawQuery: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for ch in rawQuery {
            if ch.isLetter || ch.isNumber || ch == "_" {
                current.append(ch)
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    // MARK: - SQLite Helpers

    private func execSQL(_ sql: String) throws {
        guard let db else { throw SessionMemoryStoreError.executeFailed("Database is closed.") }
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errPtr)
        if rc != SQLITE_OK {
            let msg = errPtr.map { String(cString: $0) } ?? "SQLite error \(rc)"
            if let errPtr { sqlite3_free(errPtr) }
            throw SessionMemoryStoreError.executeFailed(msg)
        }
    }

    private func readMessageRow(_ stmt: OpaquePointer) -> PersistedSessionMessage {
        PersistedSessionMessage(
            id: sqlite3_column_int64(stmt, 0),
            sessionID: columnString(stmt, 1),
            chatID: columnString(stmt, 2),
            role: columnString(stmt, 3),
            content: columnString(stmt, 4),
            source: columnString(stmt, 5),
            isArchived: sqlite3_column_int(stmt, 6) != 0,
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
        )
    }

    private func columnString(_ stmt: OpaquePointer, _ index: Int32) -> String {
        sqlite3_column_text(stmt, index).map { String(cString: $0) } ?? ""
    }

    private func columnOptionalString(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return sqlite3_column_text(stmt, index).map { String(cString: $0) }
    }

    private func bindOptionalText(_ stmt: OpaquePointer, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func querySingleInt(_ db: OpaquePointer, _ sql: String) -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }
}
