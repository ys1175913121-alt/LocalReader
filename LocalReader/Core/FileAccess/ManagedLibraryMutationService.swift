import Foundation

enum ManagedLibraryMutationError: LocalizedError, Equatable {
    case invalidManagedRoot
    case missingManagedSource
    case invalidName
    case unsupportedExtensionChange
    case invalidDestination
    case sourceOutsideManagedRoot
    case sourceIsNotRegularFile
    case destinationExists
    case rollbackFailed

    var errorDescription: String? {
        switch self {
        case .invalidManagedRoot:
            L10n.text("本地阅读目录不可用。")
        case .missingManagedSource:
            L10n.text("这个项目不是本地阅读目录中的文件。")
        case .invalidName:
            L10n.text("请输入有效的文件名。")
        case .unsupportedExtensionChange:
            L10n.text("不能通过重命名更改文件格式。")
        case .invalidDestination:
            L10n.text("目标文件夹无效。")
        case .sourceOutsideManagedRoot:
            L10n.text("文件不在本地阅读目录中。")
        case .sourceIsNotRegularFile:
            L10n.text("当前只支持移动或重命名文件。")
        case .destinationExists:
            L10n.text("目标位置已经存在同名文件。")
        case .rollbackFailed:
            L10n.text("保存失败，且无法恢复文件原位置。请重新扫描本地阅读文件夹。")
        }
    }
}

struct ManagedLibraryMutationService: Sendable {
    let rootURL: URL
    let repository: any ShelfRepository
    let bookmarkCoder: any BookmarkCoding

    init(
        rootURL: URL,
        repository: any ShelfRepository,
        bookmarkCoder: any BookmarkCoding
    ) {
        self.rootURL = rootURL
        self.repository = repository
        self.bookmarkCoder = bookmarkCoder
    }

    func rename(item: ShelfItem, to proposedName: String) async throws -> ShelfItem {
        let context = try await context(for: item)
        let fileName = try renamedFileName(
            proposedName,
            originalName: context.sourceURL.lastPathComponent
        )
        let destination = context.sourceURL
            .deletingLastPathComponent()
            .appendingPathComponent(fileName, isDirectory: false)
        if destination.path == context.sourceURL.path {
            return item
        }
        return try await mutate(
            item: item,
            source: context.source,
            sourceURL: context.sourceURL,
            destinationURL: destination,
            updateDisplayName: true
        )
    }

    func move(
        item: ShelfItem,
        toRelativeDirectory rawDirectory: String?
    ) async throws -> ShelfItem {
        let context = try await context(for: item)
        let destinationDirectory = try destinationDirectory(for: rawDirectory)
        let destination = destinationDirectory.appendingPathComponent(
            context.sourceURL.lastPathComponent,
            isDirectory: false
        )
        if destination.path == context.sourceURL.path {
            return item
        }
        let createdDirectories = try createDestinationDirectoryIfNeeded(
            destinationDirectory
        )
        return try await mutate(
            item: item,
            source: context.source,
            sourceURL: context.sourceURL,
            destinationURL: destination,
            updateDisplayName: false,
            rollbackDirectories: createdDirectories
        )
    }

    private func context(
        for item: ShelfItem
    ) async throws -> (source: ContentSource, sourceURL: URL) {
        let root = try validatedRoot()
        guard let sourceID = item.activeSourceID,
              let source = try await repository.source(id: sourceID),
              source.shelfItemID == item.id,
              let rawPath = source.managedRelativePath,
              let path = try? ManagedRelativePath(rawPath),
              path.value == rawPath
        else {
            throw ManagedLibraryMutationError.missingManagedSource
        }
        let sourceURL = root.appendingPathComponent(path.value, isDirectory: false)
        try validateRegularSource(sourceURL, under: root)
        return (source, sourceURL)
    }

    private func validatedRoot() throws -> URL {
        let root = rootURL.standardizedFileURL
        let values = try root.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        )
        guard values.isDirectory == true,
              values.isSymbolicLink != true
        else {
            throw ManagedLibraryMutationError.invalidManagedRoot
        }
        return root
    }

    private func validateRegularSource(_ sourceURL: URL, under root: URL) throws {
        guard isDescendant(sourceURL, of: root) else {
            throw ManagedLibraryMutationError.sourceOutsideManagedRoot
        }
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let resolvedSource = sourceURL.resolvingSymlinksInPath().standardizedFileURL
        guard isDescendant(resolvedSource, of: resolvedRoot) else {
            throw ManagedLibraryMutationError.sourceOutsideManagedRoot
        }
        try rejectSymbolicLinkComponents(in: sourceURL, under: root)
        let values = try sourceURL.resourceValues(
            forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        )
        guard values.isRegularFile == true,
              values.isDirectory != true,
              values.isSymbolicLink != true
        else {
            throw ManagedLibraryMutationError.sourceIsNotRegularFile
        }
    }

    private func rejectSymbolicLinkComponents(
        in sourceURL: URL,
        under root: URL
    ) throws {
        let components = sourceURL.standardizedFileURL.pathComponents
            .dropFirst(root.standardizedFileURL.pathComponents.count)
        var current = root
        for component in components {
            current.appendPathComponent(component)
            let values = try current.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink != true else {
                throw ManagedLibraryMutationError.sourceIsNotRegularFile
            }
        }
    }

    private func renamedFileName(
        _ rawName: String,
        originalName: String
    ) throws -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              !name.hasPrefix("."),
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains("\0"),
              name != ".",
              name != ".."
        else {
            throw ManagedLibraryMutationError.invalidName
        }

        let originalExtension = (originalName as NSString).pathExtension
        let proposedExtension = (name as NSString).pathExtension
        let finalName: String
        if proposedExtension.isEmpty {
            finalName = originalExtension.isEmpty
                ? name
                : "\(name).\(originalExtension)"
        } else {
            guard proposedExtension.caseInsensitiveCompare(originalExtension) == .orderedSame else {
                throw ManagedLibraryMutationError.unsupportedExtensionChange
            }
            finalName = name
        }
        let stem = (finalName as NSString).deletingPathExtension
        guard !stem.isEmpty, stem != ".", stem != ".." else {
            throw ManagedLibraryMutationError.invalidName
        }
        return finalName
    }

    private func destinationDirectory(for rawDirectory: String?) throws -> URL {
        let root = try validatedRoot()
        guard let rawDirectory else { return root }
        let trimmed = rawDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let path = try? ManagedRelativePath(trimmed),
              path.value == trimmed,
              !path.value.split(separator: "/").contains(where: {
                  $0.hasPrefix(".")
              })
        else {
            throw ManagedLibraryMutationError.invalidDestination
        }
        let destination = root.appendingPathComponent(path.value, isDirectory: true)
        guard isDescendant(destination, of: root) else {
            throw ManagedLibraryMutationError.invalidDestination
        }
        return destination
    }

    private func createDestinationDirectoryIfNeeded(_ destination: URL) throws -> [URL] {
        let root = try validatedRoot()
        let relativeComponents = destination.pathComponents.dropFirst(root.pathComponents.count)
        var current = root
        var createdDirectories: [URL] = []
        do {
            for component in relativeComponents {
                current.appendPathComponent(component, isDirectory: true)
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: current.path, isDirectory: &isDirectory) {
                    let values = try current.resourceValues(
                        forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
                    )
                    guard isDirectory.boolValue,
                          values.isDirectory == true,
                          values.isSymbolicLink != true
                    else {
                        throw ManagedLibraryMutationError.invalidDestination
                    }
                } else {
                    try FileManager.default.createDirectory(
                        at: current,
                        withIntermediateDirectories: false
                    )
                    createdDirectories.append(current)
                }
            }
            return createdDirectories
        } catch {
            removeEmptyDirectories(createdDirectories)
            throw error
        }
    }

    private func mutate(
        item: ShelfItem,
        source: ContentSource,
        sourceURL: URL,
        destinationURL: URL,
        updateDisplayName: Bool,
        rollbackDirectories: [URL] = []
    ) async throws -> ShelfItem {
        let root = try validatedRoot()
        guard isDescendant(destinationURL, of: root) else {
            throw ManagedLibraryMutationError.invalidDestination
        }
        guard !FileManager.default.fileExists(atPath: destinationURL.path) else {
            throw ManagedLibraryMutationError.destinationExists
        }

        try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
        do {
            let bookmarkData = try bookmarkCoder.encode(url: destinationURL)
            let fingerprint = try FileFingerprint.make(url: destinationURL)
            let relativePath = try relativePath(for: destinationURL, under: root)
            var updatedItem = item
            updatedItem.rebindSource(
                originalFileName: destinationURL.lastPathComponent,
                bookmarkData: bookmarkData,
                fingerprint: fingerprint
            )
            if updateDisplayName && item.displayName == item.originalTitle {
                updatedItem.rename(
                    to: destinationURL.deletingPathExtension().lastPathComponent
                )
            }
            var updatedSource = source
            updatedSource.bookmarkData = bookmarkData
            updatedSource.displayLocation = relativePath.value
            updatedSource.managedRelativePath = relativePath.value
            updatedSource.availability = .available
            updatedSource.updatedAt = .now
            let manifest = updatedItem.format.isImage
                ? SingleImageManifest.make(item: updatedItem, source: updatedSource)
                : nil
            try await repository.saveManagedMutation(
                item: updatedItem,
                source: updatedSource,
                manifest: manifest
            )
            return updatedItem
        } catch {
            do {
                try FileManager.default.moveItem(at: destinationURL, to: sourceURL)
            } catch {
                throw ManagedLibraryMutationError.rollbackFailed
            }
            removeEmptyDirectories(rollbackDirectories)
            throw error
        }
    }

    private func removeEmptyDirectories(_ directories: [URL]) {
        for directory in directories.reversed() {
            guard let contents = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            ), contents.isEmpty else {
                continue
            }
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func relativePath(
        for url: URL,
        under root: URL
    ) throws -> ManagedRelativePath {
        let rootComponents = root.pathComponents
        let childComponents = url.standardizedFileURL.pathComponents
        guard childComponents.count > rootComponents.count,
              childComponents.starts(with: rootComponents)
        else {
            throw ManagedLibraryMutationError.invalidDestination
        }
        return try ManagedRelativePath(
            childComponents.dropFirst(rootComponents.count).joined(separator: "/")
        )
    }

    private func isDescendant(_ url: URL, of root: URL) -> Bool {
        let rootComponents = root.standardizedFileURL.pathComponents
        let childComponents = url.standardizedFileURL.pathComponents
        return childComponents.count > rootComponents.count
            && childComponents.starts(with: rootComponents)
    }
}
