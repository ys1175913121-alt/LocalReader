import CommonCrypto
import CryptoKit
import Foundation
import GRDB
import SQLite3

enum PrivacyError: LocalizedError, Equatable {
    case shortPassword, mismatch, invalidPassword, unavailable, publicDirectory, busy

    var errorDescription: String? {
        switch self {
        case .shortPassword: L10n.text("请设置至少 6 位的密码。")
        case .mismatch: L10n.text("两次输入的密码不一致。")
        case .invalidPassword: L10n.text("密码不正确，请重试。")
        case .unavailable: L10n.text("无法读写隐私书架，请检查本机存储。")
        case .publicDirectory: L10n.text("普通书架会扫描这个位置。请先把文件移到其他目录，再从隐私书架导入。")
        case .busy: L10n.text("请先在另一个窗口锁定隐私书架。")
        }
    }
}

// Only the encrypted database is persisted. The original books stay at their
// user-selected URLs. A session can never write into a later, recreated vault.
final class PrivateVault: @unchecked Sendable {
    private let file: URL
    private let lock = NSLock()
    private var activeID: UUID?
    private static let header = Data("LRV1".utf8)
    private static let saltSize = 16

    init(support: URL) {
        file = support.appendingPathComponent("PrivateLibrary/vault")
    }

    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    // The existing public salt is unique per vault and survives container moves.
    func attempts() throws -> PrivacyAttempts {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = Self.header.count + Self.saltSize
        guard let prefix = try handle.read(upToCount: size), prefix.count == size else {
            throw PrivacyError.unavailable
        }
        return PrivacyAttempts(account: prefix.base64EncodedString(),
                               fallback: file.deletingLastPathComponent().appendingPathComponent("attempts"))
    }

    static func validate(_ password: String, confirmation: String) throws {
        guard password.trimmingCharacters(in: .whitespacesAndNewlines).count >= 6 else {
            throw PrivacyError.shortPassword
        }
        guard password == confirmation else { throw PrivacyError.mismatch }
    }

    static func validateSource(_ url: URL, publicRoot: URL) throws {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents.map { $0.lowercased() }
        let root = publicRoot.standardizedFileURL.resolvingSymlinksInPath().pathComponents.map { $0.lowercased() }
        if path.starts(with: root) || root.starts(with: path) { throw PrivacyError.publicDirectory }
    }

    private func derive(_ password: String, salt: Data) throws -> SymmetricKey {
        let input = Array(password.precomposedStringWithCanonicalMapping.utf8)
        var key = [UInt8](repeating: 0, count: 32)
        let status = input.withUnsafeBytes { bytes in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                    bytes.bindMemory(to: Int8.self).baseAddress, bytes.count,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress, saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &key, 32)
            }
        }
        guard status == kCCSuccess else { throw PrivacyError.unavailable }
        return SymmetricKey(data: key)
    }

    // Called on a worker task. A nil confirmation can only unlock an existing vault.
    func open(password: String, confirmation: String?, id: UUID) throws -> AppDatabase {
        let creating = confirmation != nil
        let prefix: Data
        let key: SymmetricKey
        let plaintext: Data?
        if let confirmation {
            try Self.validate(password, confirmation: confirmation)
            guard !exists else { throw PrivacyError.unavailable }
            var generator = SystemRandomNumberGenerator()
            let salt = Data((0..<Self.saltSize).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            prefix = Self.header + salt
            key = try derive(password, salt: salt)
            plaintext = nil
        } else {
            guard !password.isEmpty, exists else { throw PrivacyError.invalidPassword }
            let data = try Data(contentsOf: file)
            prefix = data.prefix(Self.header.count + Self.saltSize)
            guard prefix.starts(with: Self.header), prefix.count == Self.header.count + Self.saltSize else {
                throw PrivacyError.unavailable
            }
            key = try derive(password, salt: prefix.suffix(Self.saltSize))
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(prefix.count))
            do { plaintext = try AES.GCM.open(box, using: key, authenticating: prefix) }
            catch { throw PrivacyError.invalidPassword }
        }
        try Task.checkCancellation()
        let queue = try DatabaseQueue()
        try queue.writeWithoutTransaction { db in
            if let plaintext { try Self.restore(plaintext, in: db) }
            try db.execute(sql: "PRAGMA temp_store = MEMORY")
        }
        let database = AppDatabase(writer: queue, persist: { [self] db in
            try save(db, id: id, key: key, prefix: prefix)
        })
        try database.migrate()
        try lock.withLock {
            guard activeID == nil, exists != creating else { throw PrivacyError.busy }
            activeID = id
        }
        do {
            if creating {
                var folder = file.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try folder.setResourceValues(flags)
                try queue.writeWithoutTransaction { db in try database.persist?(db) }
            }
            return database
        } catch {
            close(id: id)
            throw error
        }
    }

    private static func restore(_ bytes: Data, in db: Database) throws {
        let count = Int64(bytes.count)
        guard count > 0, let buf = sqlite3_malloc64(UInt64(count)) else { throw PrivacyError.unavailable }
        bytes.copyBytes(to: buf.assumingMemoryBound(to: UInt8.self), count: bytes.count)
        // FREEONCLOSE transfers ownership to SQLite, including on failure.
        let flags = UInt32(SQLITE_DESERIALIZE_FREEONCLOSE | SQLITE_DESERIALIZE_RESIZEABLE)
        guard sqlite3_deserialize(db.sqliteConnection, "main", buf.assumingMemoryBound(to: UInt8.self),
                                  count, count, flags) == SQLITE_OK else { throw PrivacyError.unavailable }
    }

    private func save(_ db: Database, id: UUID, key: SymmetricKey, prefix: Data) throws {
        var count: Int64 = 0
        guard let ptr = sqlite3_serialize(db.sqliteConnection, "main", &count, 0) else {
            throw PrivacyError.unavailable
        }
        defer { sqlite3_free(ptr) }
        let data = Data(bytesNoCopy: ptr, count: Int(count), deallocator: .none)
        guard let sealed = try AES.GCM.seal(data, using: key, authenticating: prefix).combined else {
            throw PrivacyError.unavailable
        }
        try lock.withLock {
            guard activeID == id else { throw CancellationError() }
            try (prefix + sealed).write(to: file, options: [.atomic, .completeFileProtection])
        }
    }

    func close(id: UUID) {
        lock.withLock { if activeID == id { activeID = nil } }
    }

    func delete() throws {
        try lock.withLock {
            guard activeID == nil else { throw PrivacyError.busy }
            if exists { try FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        }
    }
}
