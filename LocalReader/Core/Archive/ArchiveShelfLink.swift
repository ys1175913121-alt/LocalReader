import Foundation
import CryptoKit
import LocalAuthentication
import Security

/// A shelf entry refers to one book, not to any decrypted output. Keep the
/// original file-provider grants, including parent grants for split sets.
struct ArchiveShelfLink: Codable, Sendable {
    private static let marker = Data("LocalReader.Archive/1\n".utf8)
    let bookmarks: [Data]
    let child: String?
    let lastPart: Int
    let title: String
    let isPDF: Bool
    let pages: Int
    let memberID: Int

    static func decode(_ data: Data) -> Self? {
        guard data.starts(with: marker) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data.dropFirst(marker.count))
    }

    func encode() throws -> Data { Self.marker + (try JSONEncoder().encode(self)) }

    func matches(_ book: SevenZipCatalogue.Book) -> Bool {
        book.isPDF == isPDF && book.title == title && book.id == memberID
    }

    func resolve(coder: any BookmarkCoding = SystemBookmarkCoder()) throws -> SevenZipSource {
        let grants = try bookmarks.map { try coder.resolve(data: $0).url }
        guard let root = grants.first, grants.allSatisfy(\.isFileURL) else { throw SevenZipFailure.invalid }
        if let child {
            guard try ArchivePath(child).value == child, !child.contains("/") else { throw SevenZipFailure.invalid }
            return SevenZipSource(first: root.appendingPathComponent(child), grants: grants, lastKnownPart: lastPart)
        }
        return SevenZipSource(first: root, grants: grants, lastKnownPart: lastPart)
    }

    func rebound(to source: SevenZipSource, coder: any BookmarkCoding = SystemBookmarkCoder()) throws -> Self {
        let direct = source.grants.contains { $0.standardizedFileURL == source.first.standardizedFileURL }
        let urls = direct ? [source.first] + source.grants.filter { $0.standardizedFileURL != source.first.standardizedFileURL }
                          : source.grants
        guard !urls.isEmpty, direct || urls.first?.standardizedFileURL.path == source.first.deletingLastPathComponent().standardizedFileURL.path
        else { throw SevenZipFailure.invalid }
        let data = try urls.map { url in
            try Task.checkCancellation()
            return try SecurityScope.system.withAccess(to: url) { try coder.encode(url: $0) }
        }
        return Self(bookmarks: data, child: direct ? nil : source.first.lastPathComponent,
                    lastPart: source.lastKnownPart, title: title, isPDF: isPDF, pages: pages, memberID: memberID)
    }

    static func content(source input: SevenZipSource, book: SevenZipCatalogue.Book, pages: Int,
                        coder: any BookmarkCoding = SystemBookmarkCoder()) throws -> ImportedShelfContent {
        let link = try Self(bookmarks: [], child: nil, lastPart: 0, title: book.title,
                            isPDF: book.isPDF, pages: pages, memberID: book.id).rebound(to: input, coder: coder)
        return try link.content(source: input, book: book, createdAt: .now)
    }

    // Resolve the grants once for the whole archive, including multi-volume sets.
    static func contents(source: SevenZipSource, books: [SevenZipCatalogue.Book]) async throws -> [ImportedShelfContent] {
        guard let first = books.first else { throw SevenZipFailure.empty }
        let base = try Self(bookmarks: [], child: nil, lastPart: 0, title: first.title,
                            isPDF: first.isPDF, pages: 0, memberID: first.id).rebound(to: source)
        let now = Date.now
        return try books.map { book in
            try Task.checkCancellation()
            let link = Self(bookmarks: base.bookmarks, child: base.child, lastPart: base.lastPart,
                            title: book.title, isPDF: book.isPDF, pages: book.isPDF ? 0 : book.entries.count,
                            memberID: book.id)
            return try link.content(source: source, book: book, createdAt: now)
        }
    }

    private func content(source input: SevenZipSource, book: SevenZipCatalogue.Book,
                         createdAt: Date) throws -> ImportedShelfContent {
        let data = try encode()
        let id = UUID(), sourceID = UUID()
        let fingerprint = Self.key(input.first, book: book)
        let name = input.first.lastPathComponent
        let item = ShelfItem(id: id, bookmarkData: data, originalFileName: name,
                             displayName: book.title, fileFingerprint: fingerprint,
                             format: book.isPDF ? .pdf : (input.isZIP ? .zip : input.isRAR ? .rar : .sevenZip), sourceKind: .archive,
                             readerKind: book.isPDF ? .pdf : .imagePages, activeSourceID: sourceID,
                             status: .available, createdAt: createdAt)
        let source = ContentSource(id: sourceID, shelfItemID: id, kind: .archive,
            bookmarkData: data, secretReference: nil, displayLocation: name + "/" + book.title,
            managedRelativePath: nil, relativeOutputPath: nil, archiveAccessMode: .direct,
            availability: .available, createdAt: .now, updatedAt: .now)
        return ImportedShelfContent(item: item, source: source, manifest: nil)
    }

    static func key(_ file: URL, book: SevenZipCatalogue.Book) -> String {
        let path = file.standardizedFileURL.path + "\n\(book.id)\n\(book.isPDF)\n" + book.title
        return "archive:" + Data(SHA256.hash(data: Data(path.utf8))).base64EncodedString()
    }
}

extension ShelfItem {
    var archiveLink: ArchiveShelfLink? { ArchiveShelfLink.decode(bookmarkData) }
}

/// Only an explicit opt-in on a regular shelf may write a password. Read it
/// only after the user taps the biometric action, never during shelf scans.
enum ArchiveKeychain {
    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { L10n.text("无法使用生物识别，请手动输入密码。") }
    }

    static var available: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    private static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecUseDataProtectionKeychain as String: true,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "LocalReader") + ".archive",
         kSecAttrAccount as String: id.uuidString]
    }

    static func save(_ password: String, id: UUID) async throws {
        guard !password.isEmpty, available, let acl = SecAccessControlCreateWithFlags(nil,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil)
        else { throw Failure.unavailable }
        var attributes = query(id)
        attributes[kSecValueData as String] = Data(password.utf8)
        attributes[kSecAttrAccessControl as String] = acl
        guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { throw Failure.unavailable }
    }

    static func contains(id: UUID) async -> Bool {
        var request = query(id)
        let context = LAContext()
        context.interactionNotAllowed = true
        request[kSecUseAuthenticationContext as String] = context
        request[kSecReturnAttributes as String] = true
        let status = SecItemCopyMatching(request as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    static func read(id: UUID) async throws -> String {
        let context = LAContext()
        context.localizedReason = L10n.text("读取压缩包密码")
        var request = query(id)
        request[kSecUseAuthenticationContext as String] = context
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let password = String(data: data, encoding: .utf8)
        else { throw Failure.unavailable }
        try Task.checkCancellation()
        return password
    }

    static func remove(id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.unavailable }
    }
}
