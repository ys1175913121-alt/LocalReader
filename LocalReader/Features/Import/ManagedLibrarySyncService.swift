import Foundation

struct ManagedLibrarySyncFailure: Equatable, Sendable {
    let relativePath: String
    let message: String
}

struct ManagedLibrarySyncResult: Equatable, Sendable {
    let importedCount: Int
    let updatedCount: Int
    let skippedCount: Int
    let failures: [ManagedLibrarySyncFailure]
}

protocol ManagedLibrarySyncing: Sendable {
    func synchronize() async -> ManagedLibrarySyncResult
}

actor ManagedLibrarySyncService: ManagedLibrarySyncing {
    private let rootURL: URL
    private let scanner: any ManagedLibraryScanning
    private let repository: any ShelfRepository
    private let fileImportService: FileImportService
    private let directoryImportService: DirectoryImportService
    private var inFlight: Task<ManagedLibrarySyncResult, Never>?

    init(
        rootURL: URL,
        scanner: any ManagedLibraryScanning,
        repository: any ShelfRepository,
        fileImportService: FileImportService,
        directoryImportService: DirectoryImportService
    ) {
        self.rootURL = rootURL
        self.scanner = scanner
        self.repository = repository
        self.fileImportService = fileImportService
        self.directoryImportService = directoryImportService
    }

    func synchronize() async -> ManagedLibrarySyncResult {
        if let inFlight {
            return await inFlight.value
        }

        let rootURL = rootURL
        let scanner = scanner
        let repository = repository
        let fileImportService = fileImportService
        let directoryImportService = directoryImportService
        let task = Task.detached(priority: .utility) {
            await Self.runSync(
                rootURL: rootURL,
                scanner: scanner,
                repository: repository,
                fileImportService: fileImportService,
                directoryImportService: directoryImportService
            )
        }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private nonisolated static func runSync(
        rootURL: URL,
        scanner: any ManagedLibraryScanning,
        repository: any ShelfRepository,
        fileImportService: FileImportService,
        directoryImportService: DirectoryImportService
    ) async -> ManagedLibrarySyncResult {
        let candidates: [ManagedLibraryCandidate]
        do {
            candidates = try scanner.scan(rootURL: rootURL)
        } catch {
            return ManagedLibrarySyncResult(
                importedCount: 0,
                updatedCount: 0,
                skippedCount: 0,
                failures: [
                    ManagedLibrarySyncFailure(
                        relativePath: "",
                        message: L10n.text("无法扫描本地阅读目录。")
                    )
                ]
            )
        }

        let managedSources: [ContentSource]
        let ignoredPaths: Set<String>
        do {
            managedSources = try await repository.managedSources()
            ignoredPaths = Set(
                try await repository.ignoredManagedSources()
                    .filter { $0.state == .ignored }
                    .map(\.relativePath)
            )
        } catch {
            return ManagedLibrarySyncResult(
                importedCount: 0,
                updatedCount: 0,
                skippedCount: 0,
                failures: [
                    ManagedLibrarySyncFailure(
                        relativePath: "",
                        message: L10n.text("无法读取书架记录。")
                    )
                ]
            )
        }

        let sourcesByPath = Dictionary(
            uniqueKeysWithValues: managedSources.compactMap { source in
                source.managedRelativePath.map { ($0, source) }
            }
        )
        let candidatePaths = Set(candidates.map(\.relativePath))
        var importedCount = 0
        var updatedCount = 0
        var skippedCount = 0
        var failures: [ManagedLibrarySyncFailure] = []

        for candidate in candidates {
            if ignoredPaths.contains(candidate.relativePath) {
                skippedCount += 1
                continue
            }

            do {
                let relativePath = try ManagedRelativePath(candidate.relativePath)
                if let source = sourcesByPath[candidate.relativePath] {
                    guard let item = try await repository.item(id: source.shelfItemID) else {
                        throw ManagedLibrarySyncError.missingShelfItem
                    }

                    switch (candidate.kind, source.kind) {
                    case (.directory, .imageDirectory):
                        let wasUnavailable = item.status != .available
                            || source.availability != .available
                        let refreshed = try await directoryImportService.refreshManagedDirectory(
                            item: item,
                            source: source,
                            url: candidate.url
                        )
                        if wasUnavailable
                            || refreshed.item.fileFingerprint != item.fileFingerprint
                        {
                            updatedCount += 1
                        } else {
                            skippedCount += 1
                        }
                    case (.file, .archive),
                         (.file, .localFile) where item.supportsTextCount:
                        let needsAvailabilityRefresh = item.status != .available
                            || source.availability != .available
                        let needsContentRefresh: Bool
                        if needsAvailabilityRefresh {
                            needsContentRefresh = true
                        } else {
                            needsContentRefresh = try FileFingerprint.make(
                                url: candidate.url
                            ) != item.fileFingerprint
                        }

                        if needsContentRefresh {
                            _ = try await fileImportService.refreshManagedFile(
                                item: item,
                                source: source,
                                url: candidate.url
                            )
                            updatedCount += 1
                        } else {
                            skippedCount += 1
                        }
                    case (.file, .localFile):
                        if item.status != .available || source.availability != .available {
                            try await repository.markManagedSourceAvailable(itemID: item.id)
                            updatedCount += 1
                        } else {
                            skippedCount += 1
                        }
                    default:
                        throw ManagedLibrarySyncError.sourceKindChanged
                    }
                    continue
                }

                switch candidate.kind {
                case .file:
                    _ = try await fileImportService.importManagedFile(
                        url: candidate.url,
                        relativePath: relativePath
                    )
                case .directory:
                    _ = try await directoryImportService.importManagedDirectory(
                        url: candidate.url,
                        relativePath: relativePath
                    )
                }
                importedCount += 1
            } catch {
                failures.append(
                    ManagedLibrarySyncFailure(
                        relativePath: candidate.relativePath,
                        message: failureMessage(for: error)
                    )
                )
            }
        }

        for source in managedSources {
            guard let relativePath = source.managedRelativePath,
                  !candidatePaths.contains(relativePath)
            else {
                continue
            }
            if source.availability == .unavailable {
                skippedCount += 1
                continue
            }
            do {
                try await repository.markUnavailable(itemID: source.shelfItemID)
                updatedCount += 1
            } catch {
                failures.append(
                    ManagedLibrarySyncFailure(
                        relativePath: relativePath,
                        message: failureMessage(for: error)
                    )
                )
            }
        }

        return ManagedLibrarySyncResult(
            importedCount: importedCount,
            updatedCount: updatedCount,
            skippedCount: skippedCount,
            failures: failures
        )
    }

    private nonisolated static func failureMessage(for error: Error) -> String {
        if let localized = error as? LocalizedError,
           let message = localized.errorDescription,
           !message.isEmpty
        {
            return message
        }
        return L10n.text("无法处理这个项目。")
    }
}

private enum ManagedLibrarySyncError: LocalizedError {
    case missingShelfItem
    case sourceKindChanged

    var errorDescription: String? {
        switch self {
        case .missingShelfItem:
            L10n.text("书架记录不完整，无法更新这个项目。")
        case .sourceKindChanged:
            L10n.text("项目类型已经改变，请先从书架移除旧记录。")
        }
    }
}
