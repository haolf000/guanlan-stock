import Foundation

// User-requested, unencrypted local database storage. Secrets never enter
// app-state JSON, preferences, history or the web bridge's replies.
protocol CredentialAccess {
    var exists: Bool { get }
    func read() throws -> String?
    func save(_ key: String) throws
    func remove() throws
}

struct DatabaseCredentialStore: CredentialAccess {
    let storage: Storage
    var exists: Bool { (try? storage.hasModelCredential()) ?? false }
    func read() throws -> String? { try storage.readModelCredential() }
    func save(_ key: String) throws { try storage.saveModelCredential(key) }
    func remove() throws { try storage.removeModelCredential() }
}

enum CredentialStatus: String { case configured, ready, missing, unavailable }

@MainActor final class CredentialCache {
    private let store: CredentialAccess
    private var secret: String?
    private var failed = false
    init(store: CredentialAccess) { self.store = store }
    var hasKey: Bool { secret != nil || store.exists }
    var status: CredentialStatus { failed ? .unavailable : secret != nil ? .ready : store.exists ? .configured : .missing }
    var persistence: String? { hasKey ? "local" : nil }

    func keyForResearch() throws -> String? {
        if let secret { return secret }
        do {
            secret = try store.read()
            failed = false
            return secret
        } catch { failed = true; throw error }
    }
    func save(_ raw: String) throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.count <= 2000 else { throw AppError("请输入有效的 API 密钥") }
        try store.save(key)
        secret = key; failed = false
    }
    func invalidate() { secret = nil; failed = false }
    func remove() throws { try store.remove(); invalidate() }
}

final class Storage {
    let directory: URL
    private var db: OpaquePointer?
    init(directory: URL? = nil) throws {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(appID, isDirectory: true)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open(self.directory.appendingPathComponent("guanlan.sqlite").path, &db) == SQLITE_OK else { throw AppError("无法打开本机数据库") }
        try execute("PRAGMA journal_mode=WAL")
        try execute("PRAGMA secure_delete=ON")
        try execute("CREATE TABLE IF NOT EXISTS credentials (account TEXT PRIMARY KEY, value TEXT NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value BLOB NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS history (id TEXT PRIMARY KEY, kind TEXT NOT NULL, created_at TEXT NOT NULL, value BLOB NOT NULL)")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.directory.appendingPathComponent("guanlan.sqlite").path)
    }
    deinit { close() }
    func close() { if let db { sqlite3_close_v2(db); self.db = nil } }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw AppError("本机数据库操作失败") }
    }
    func get<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM kv WHERE key=?", -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        key.withCString { _ = sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        guard sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { return nil }
        return try? JSONDecoder().decode(type, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0))))
    }
    func put<T: Encodable>(_ key: String, _ value: T) throws {
        let data = try JSONEncoder().encode(value)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO kv(key,value) VALUES(?,?)", -1, &statement, nil) == SQLITE_OK else { throw AppError("无法保存配置") }
        defer { sqlite3_finalize(statement) }
        key.withCString { _ = sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw AppError("无法保存本机数据") }
    }
    func append<T: Encodable>(_ value: T, kind: String, id: String) throws {
        let data = try JSONEncoder().encode(value)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO history(id,kind,created_at,value) VALUES(?,?,?,?)", -1, &statement, nil) == SQLITE_OK else { throw AppError("无法保存历史记录") }
        defer { sqlite3_finalize(statement) }
        for (index, string) in [id, kind, chinaDate()].enumerated() {
            string.withCString { _ = sqlite3_bind_text(statement, Int32(index + 1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        }
        _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 4, $0.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw AppError("无法保存历史记录") }
        try execute("DELETE FROM history WHERE id NOT IN (SELECT id FROM history WHERE kind='analysis' ORDER BY created_at DESC LIMIT 300) AND kind='analysis'")
        try execute("DELETE FROM history WHERE id NOT IN (SELECT id FROM history WHERE kind='alert' ORDER BY created_at DESC LIMIT 500) AND kind='alert'")
    }
    func history<T: Decodable>(_ kind: String, as type: T.Type, limit: Int = 100) -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM history WHERE kind=? ORDER BY created_at DESC, rowid DESC LIMIT ?", -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        kind.withCString { _ = sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        sqlite3_bind_int(statement, 2, Int32(limit))
        var records: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let bytes = sqlite3_column_blob(statement, 0), let value = try? JSONDecoder().decode(type, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))) { records.append(value) }
        }
        return records
    }
    func hasModelCredential() throws -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM credentials WHERE account='model-api-key' LIMIT 1", -1, &statement, nil) == SQLITE_OK else { throw AppError("无法检查本地模型配置") }
        defer { sqlite3_finalize(statement) }
        let status = sqlite3_step(statement)
        guard status == SQLITE_ROW || status == SQLITE_DONE else { throw AppError("无法检查本地模型配置") }
        return status == SQLITE_ROW
    }
    func readModelCredential() throws -> String? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM credentials WHERE account='model-api-key' LIMIT 1", -1, &statement, nil) == SQLITE_OK else { throw AppError("无法读取本地模型配置，请重新配置 API 密钥") }
        defer { sqlite3_finalize(statement) }
        let status = sqlite3_step(statement)
        if status == SQLITE_DONE { return nil }
        guard status == SQLITE_ROW, let text = sqlite3_column_text(statement, 0), sqlite3_column_bytes(statement, 0) <= 8000 else { throw AppError("本地模型密钥格式无效，请重新配置") }
        let key = String(cString: text)
        guard !key.isEmpty, key.count <= 2000 else { throw AppError("本地模型密钥格式无效，请重新配置") }
        return key
    }
    func saveModelCredential(_ key: String) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO credentials(account,value) VALUES('model-api-key',?)", -1, &statement, nil) == SQLITE_OK else { throw AppError("无法保存本地模型密钥") }
        defer { sqlite3_finalize(statement) }
        let result = key.withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        guard result == SQLITE_OK, sqlite3_step(statement) == SQLITE_DONE else { throw AppError("本地模型密钥保存失败") }
    }
    func removeModelCredential() throws {
        try execute("DELETE FROM credentials WHERE account='model-api-key'")
        try execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }
    func wipe() throws {
        close()
        // Only this app's dedicated directory is owned by the cleanup operation.
        guard directory.lastPathComponent == appID else { throw AppError("清理目录校验失败") }
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }
}
