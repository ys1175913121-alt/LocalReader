import Foundation

enum ManagedLibraryScannerError: Error, Equatable {
    case invalidRoot
}

enum ManagedLibraryCandidateKind: Equatable, Sendable {
    case file
    case directory
}

struct ManagedLibraryCandidate: Equatable, Sendable {
    let url: URL
    let relativePath: String
    let kind: ManagedLibraryCandidateKind
}

protocol ManagedLibraryScanning: Sendable {
    func scan(rootURL: URL) throws -> [ManagedLibraryCandidate]
}

struct ManagedLibraryScanner: ManagedLibraryScanning {
    private struct DiscoveredFile {
        let url: URL
        let path: ManagedRelativePath
        let format: FileFormat
    }

    func scan(rootURL: URL) throws -> [ManagedLibraryCandidate] {
        let root = rootURL.standardizedFileURL
        let rootValues = try root.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        )
        guard rootValues.isDirectory == true,
              rootValues.isSymbolicLink != true
        else {
            throw ManagedLibraryScannerError.invalidRoot
        }

        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isRegularFileKey,
            .isHiddenKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .fileSizeKey,
        ]
        var enumerationError: Error?
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, error in
                enumerationError = error
                return false
            }
        ) else {
            throw CocoaError(.fileReadUnknown)
        }

        var discoveredFiles: [DiscoveredFile] = []
        while let url = enumerator.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: keys)
            if values.isHidden == true
                || values.isSymbolicLink == true
                || (values.isPackage == true && values.isDirectory == true)
            {
                if values.isDirectory == true
                    || (values.isPackage == true && values.isDirectory == true)
                {
                    enumerator.skipDescendants()
                }
                continue
            }

            if values.isDirectory == true { continue }
            guard values.isRegularFile == true,
                  let format = try detectedFormat(at: url),
                  let relativePath = try relativePath(for: url, under: root)
            else {
                continue
            }

            discoveredFiles.append(
                DiscoveredFile(
                    url: url,
                    path: relativePath,
                    format: format
                )
            )
        }
        if let enumerationError {
            throw enumerationError
        }

        let imageDirectoryPaths = Set(discoveredFiles.compactMap { file -> String? in
            guard file.format.isImage, file.path.value.contains("/") else { return nil }
            return (file.path.value as NSString).deletingLastPathComponent
        })

        var candidates = try imageDirectoryPaths.map { rawPath in
            let path = try ManagedRelativePath(rawPath)
            return ManagedLibraryCandidate(
                url: root.appendingPathComponent(path.value, isDirectory: true),
                relativePath: path.value,
                kind: .directory
            )
        }
        candidates.append(
            contentsOf: discoveredFiles.compactMap { file in
                if file.format.isImage && file.path.value.contains("/") { return nil }

                return ManagedLibraryCandidate(
                    url: file.url,
                    relativePath: file.path.value,
                    kind: .file
                )
            }
        )

        return sorted(candidates)
    }

    private func detectedFormat(at url: URL) throws -> FileFormat? {
        if let format = FormatSniffer.knownFormat(forExtension: url.pathExtension) {
            return format
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let prefix = try handle.read(upToCount: 16) ?? Data()
        let format = FormatSniffer.detect(
            prefix: prefix,
            fileExtension: url.pathExtension
        )
        if format != .unknown {
            return format
        }
        return ImageTypeDetector.detect(url: url)
    }

    private func relativePath(
        for url: URL,
        under root: URL
    ) throws -> ManagedRelativePath? {
        let rootComponents = root.standardizedFileURL.pathComponents
        let childComponents = url.standardizedFileURL.pathComponents
        guard childComponents.count > rootComponents.count,
              childComponents.starts(with: rootComponents)
        else {
            return nil
        }
        return try ManagedRelativePath(
            childComponents
                .dropFirst(rootComponents.count)
                .joined(separator: "/")
        )
    }

    private func sorted(
        _ candidates: [ManagedLibraryCandidate]
    ) -> [ManagedLibraryCandidate] {
        let comparator = NaturalPathSort()
        return candidates.sorted { lhs, rhs in
            switch comparator.compare(lhs.relativePath, rhs.relativePath) {
            case .orderedAscending:
                return true
            case .orderedDescending:
                return false
            case .orderedSame:
                return lhs.relativePath.utf8.lexicographicallyPrecedes(
                    rhs.relativePath.utf8
                )
            }
        }
    }
}
