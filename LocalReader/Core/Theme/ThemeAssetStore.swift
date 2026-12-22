import Foundation

struct ThemeStoredAsset: Equatable, Sendable {
    let asset: ThemeAsset
    let imageURL: URL
    let thumbnailURL: URL
}

enum ThemeAssetStoreError: Error, Equatable {
    case unsupportedFormat
    case unreadable
    case animatedImageUnsupported
    case invalidAssetFileName
    case fileOperationFailed
}

struct ThemeAssetStore: Sendable {
    let rootURL: URL
    let processor: ThemeImageProcessor

    init(
        rootURL: URL,
        processor: ThemeImageProcessor = ThemeImageProcessor()
    ) throws {
        self.rootURL = rootURL
        self.processor = processor
        do {
            try FileManager.default.createDirectory(
                at: rootURL,
                withIntermediateDirectories: true
            )
        } catch {
            throw ThemeAssetStoreError.fileOperationFailed
        }
    }

    func importAsset(
        from sourceURL: URL,
        source: ThemeAssetSource = .userImported,
        licenseText: String? = nil
    ) throws -> ThemeStoredAsset {
        let metadata: ThemeImageMetadata
        do {
            metadata = try processor.inspect(url: sourceURL)
        } catch let error as ThemeImageProcessorError {
            switch error {
            case .unsupportedFormat:
                throw ThemeAssetStoreError.unsupportedFormat
            case .animatedImageUnsupported:
                throw ThemeAssetStoreError.animatedImageUnsupported
            case .unreadable:
                throw ThemeAssetStoreError.unreadable
            case .cannotCreateDerivative:
                throw ThemeAssetStoreError.fileOperationFailed
            }
        } catch {
            throw ThemeAssetStoreError.unreadable
        }

        let assetID = UUID()
        let imageURL = rootURL.appendingPathComponent("\(assetID.uuidString).jpg")
        let thumbnailURL = rootURL.appendingPathComponent(
            "\(assetID.uuidString)-thumb.jpg"
        )
        do {
            try processor.writeJPEGDerivative(
                from: sourceURL,
                to: imageURL,
                maxPixelDimension: 2400,
                quality: 0.88
            )
            try processor.writeJPEGDerivative(
                from: sourceURL,
                to: thumbnailURL,
                maxPixelDimension: 480,
                quality: 0.78
            )
            let displayValues = try imageURL.resourceValues(forKeys: [.fileSizeKey])
            let thumbnailValues = try thumbnailURL.resourceValues(
                forKeys: [.fileSizeKey]
            )
            let displayBytes = Int64(displayValues.fileSize ?? 0)
            let thumbnailBytes = Int64(thumbnailValues.fileSize ?? 0)
            let asset = ThemeAsset(
                id: assetID,
                fileName: imageURL.lastPathComponent,
                thumbnailFileName: thumbnailURL.lastPathComponent,
                source: source,
                mimeType: metadata.mimeType,
                pixelWidth: metadata.pixelWidth,
                pixelHeight: metadata.pixelHeight,
                byteCount: displayBytes + thumbnailBytes,
                licenseText: licenseText,
                createdAt: .now
            )
            return ThemeStoredAsset(
                asset: asset,
                imageURL: imageURL,
                thumbnailURL: thumbnailURL
            )
        } catch let error as ThemeAssetStoreError {
            throw error
        } catch {
            try? FileManager.default.removeItem(at: imageURL)
            try? FileManager.default.removeItem(at: thumbnailURL)
            throw ThemeAssetStoreError.fileOperationFailed
        }
    }

    func imageURL(for asset: ThemeAsset) throws -> URL {
        try safeURL(for: asset.fileName)
    }

    func thumbnailURL(for asset: ThemeAsset) throws -> URL {
        try safeURL(for: asset.thumbnailFileName)
    }

    func delete(_ asset: ThemeAsset) throws {
        try FileManager.default.removeItemIfExists(at: imageURL(for: asset))
        try FileManager.default.removeItemIfExists(at: thumbnailURL(for: asset))
    }

    func totalByteCount() throws -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    func cleanup(unusedAssetIDs: Set<UUID>) throws -> [UUID] {
        let files = try FileManager.default.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        var removed: Set<UUID> = []
        for file in files {
            let stem = file.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "-thumb", with: "")
            guard let assetID = UUID(uuidString: stem),
                  unusedAssetIDs.contains(assetID)
            else {
                continue
            }
            try FileManager.default.removeItem(at: file)
            removed.insert(assetID)
        }
        return removed.sorted { $0.uuidString < $1.uuidString }
    }

    private func safeURL(for fileName: String) throws -> URL {
        guard !fileName.isEmpty,
              fileName == URL(fileURLWithPath: fileName).lastPathComponent,
              !fileName.contains("..")
        else {
            throw ThemeAssetStoreError.invalidAssetFileName
        }
        return rootURL.appendingPathComponent(fileName)
    }
}

private extension FileManager {
    func removeItemIfExists(at url: URL) throws {
        guard fileExists(atPath: url.path) else { return }
        try removeItem(at: url)
    }
}
