import Foundation
import Security

final class Storage {
    let directory: URL
    private var db: OpaquePointer?
    init(directory: URL? = nil) throws {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(appID, isDirectory: true)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open(self.directory.appendingPathComponent("guanlan.sqlite").path, &db) == SQLITE_OK else { throw AppError("无法打开本机数据库") }
        try execute("PRAGMA journal_mode=WAL")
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
    func wipe() throws {
        close()
        // Only this app's dedicated directory is owned by the cleanup operation.
        guard directory.lastPathComponent == appID else { throw AppError("清理目录校验失败") }
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }
}

enum KeyStore {
    static let account = "model-api-key"
    static func read() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: appID, kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ key: String) throws {
        let identity: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: appID, kSecAttrAccount as String: account]
        let data = Data(key.utf8)
        let status = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = identity; add[kSecValueData as String] = data; add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw AppError("无法保存到 macOS 钥匙串") }
        } else if status != errSecSuccess { throw AppError("无法更新 macOS 钥匙串") }
    }
    static func remove() throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: appID, kSecAttrAccount as String: account]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AppError("钥匙串密钥清理失败，请在“钥匙串访问”中删除 local.guanlan.stock") }
    }
}
